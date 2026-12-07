#!/usr/bin/env python3
"""Build and probe the dual-track fixture on the two dedicated local servers.

Run: python3 tool/web-smoke/track-probe.py [--prepare | --smoke-config]
Uses the test containers and ignored test-account state from their setup scripts.
"""
import argparse
import array
import concurrent.futures
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError
from urllib.parse import parse_qs, parse_qsl, quote, urlencode, urljoin, urlsplit, urlunsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

ROOT = Path(__file__).resolve().parents[1]
TYPES = ('jellyfin', 'emby')
TITLE = 'Sakuga Track Probe'
FILENAME = f'{TITLE} (2026).mkv'
MARKER = 'SAKUGA EMBEDDED SUBTITLE PROBE'
TONES = (440, 880)
FFMPEG = ['docker', 'exec', '-i', 'sakuga-jellyfin-test', '/usr/lib/jellyfin-ffmpeg/ffmpeg']


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Provider:
    def __init__(self, kind):
        self.kind = kind
        self.root = ROOT / f'{kind}-test'
        self.origin = f'http://127.0.0.1:{18097 if kind == "jellyfin" else 18096}'
        self.base = self.origin + ('/emby' if kind == 'emby' else '')
        self.state = json.loads((self.root / 'session.json').read_text())
        self.identity = ('Emby' if kind == 'emby' else 'MediaBrowser') + (
            ' Client="Sakuga Track Probe", Device="Docker Fixture",'
            f' DeviceId="sakuga-track-probe-{kind}", Version="1.0"'
        )
        self.device_id = f'sakuga-track-probe-{kind}'

    def request(self, method, path, body=None, token=None):
        url = path if urlsplit(path).scheme else self.base + path
        parsed, expected = urlsplit(url), urlsplit(self.origin)
        if parsed.scheme != expected.scheme or parsed.netloc != expected.netloc:
            raise RuntimeError(f'{self.kind}: refusing non-fixture origin')
        if self.kind == 'emby':
            headers = {'X-Emby-Authorization': self.identity}
            if token:
                headers['X-Emby-Token'] = token
        else:
            headers = {'Authorization': self.identity + (f', Token="{token}"' if token else '')}
        if body is not None:
            headers['Content-Type'] = 'application/json'
        req = Request(url, data=None if body is None else json.dumps(body).encode(), headers=headers, method=method)
        with build_opener(NoRedirect()).open(req, timeout=30) as response:
            return response.read()

    def api(self, *args):
        payload = self.request(*args)
        return json.loads(payload) if payload else None

    def auth(self, role):
        account = self.state[role]
        response = self.api('POST', '/Users/AuthenticateByName', {'Username': account['username'], 'Pw': account['password']})
        return response['User']['Id'], response['AccessToken']

    def find_item(self, user, token):
        query = urlencode({'UserId': user, 'Recursive': 'true', 'IncludeItemTypes': 'Movie',
                           'SearchTerm': TITLE, 'Fields': 'Path'})
        for attempt in range(20):
            data = self.api('GET', '/Items?' + query, None, token)
            items = [item for item in data['Items'] if item.get('Path', '').endswith('/' + FILENAME)]
            if len(items) == 1:
                return items[0]
            if attempt < 19:
                time.sleep(1)
        raise RuntimeError(f'{self.kind}: fixture not indexed; run --prepare and retry')


def prepare(providers):
    targets = []
    for provider in providers:
        mounts = json.loads(subprocess.check_output(['docker', 'inspect', '--format', '{{json .Mounts}}',
                                                    f'sakuga-{provider.kind}-test'], text=True))
        media = (provider.root / 'media').resolve(strict=True)
        if not any(m['Destination'] == '/media' and Path(m['Source']) == media and not m['RW'] for m in mounts):
            raise RuntimeError(f'{provider.kind}: expected isolated read-only media mount')
        folder = media / 'Movies' / TITLE
        if folder.parent.resolve() != folder.parent or folder.is_symlink():
            raise RuntimeError(f'{provider.kind}: refusing symlinked movie directory')
        target = folder / FILENAME
        subprocess.run(['git', 'check-ignore', '-q', str(target)], cwd=ROOT, check=True)
        targets.append((provider, target))
    fixture = subprocess.run([*FFMPEG, '-hide_banner', '-loglevel', 'error', '-nostdin',
                              '-f', 'lavfi', '-i', 'testsrc2=size=320x180:rate=24',
                              '-f', 'lavfi', '-i', f'sine=frequency={TONES[0]}:sample_rate=48000',
                              '-f', 'lavfi', '-i', f'sine=frequency={TONES[1]}:sample_rate=48000',
                              '-f', 'srt', '-i', 'pipe:0', '-t', '32',
                              '-map', '0:v:0', '-map', '1:a:0', '-map', '2:a:0', '-map', '3:s:0',
                              '-c:v', 'libx264', '-threads:v', '2', '-pix_fmt', 'yuv420p', '-preset', 'ultrafast',
                              '-g', '48', '-c:a', 'aac', '-b:a', '96k', '-c:s', 'srt',
                              '-metadata:s:a:0', f'title=Probe {TONES[0]} Hz', '-metadata:s:a:0', 'language=eng',
                              '-metadata:s:a:1', f'title=Probe {TONES[1]} Hz', '-metadata:s:a:1', 'language=jpn',
                              '-metadata:s:s:0', 'language=eng', '-disposition:a:0', 'default',
                              '-disposition:a:1', '0', '-disposition:s:0', 'default+forced',
                              '-f', 'matroska', 'pipe:1'],
                             input=f'1\n00:00:00,500 --> 00:00:30,000\n{MARKER}\n\n'.encode(),
                             stdout=subprocess.PIPE, check=True).stdout
    for provider, target in targets:
        target.parent.mkdir(exist_ok=True)
        # Replace atomically so the watcher cannot index a partially written MKV.
        with tempfile.NamedTemporaryFile(dir=target.parent, prefix='.probe-', delete=False) as out:
            out.write(fixture)
            outpath = Path(out.name)
        try:
            outpath.chmod(0o644)
            outpath.replace(target)
        finally:
            outpath.unlink(missing_ok=True)
        _, token = provider.auth('admin')
        provider.api('POST', '/Library/Refresh', None, token)
        print(f'{provider.kind}: installed fixture in ignored media directory and requested test-library scan', flush=True)


def report_config(providers, docker_urls):
    fixtures = []
    for provider in providers:
        viewer = provider.state['viewer']
        user, token = provider.auth('viewer')
        fixture_item = provider.find_item(user, token)
        base_url = f'http://sakuga-{provider.kind}-test:8096' if docker_urls else provider.origin
        fixtures.append({'type': provider.kind, 'baseUrl': base_url, 'username': viewer['username'],
                         'password': viewer['password'], 'directTitle': 'Big Buck Bunny',
                         'expectSubtitles': True, 'tracksTitle': fixture_item['Name']})
    output = Path(__file__).resolve().parent / '.local' / 'track-fixtures.json'
    output.parent.mkdir(mode=0o700, exist_ok=True)
    with os.fdopen(
            os.open(output, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600), 'w') as file:
        os.fchmod(file.fileno(), 0o600)
        json.dump(fixtures, file, indent=2)
    print(f'Wrote test-only, ignored browser fixture config: {output.relative_to(ROOT.parent)}')



PROFILE = {
    'Name': 'Sakuga-Web', 'MaxStreamingBitrate': 120000000, 'MaxStaticBitrate': 120000000,
    'DirectPlayProfiles': [{'Container': 'mp4', 'Type': 'Video', 'VideoCodec': 'h264', 'AudioCodec': 'aac'}],
    'TranscodingProfiles': [{'Container': 'ts', 'Type': 'Video', 'VideoCodec': 'h264', 'AudioCodec': 'aac',
                             'Protocol': 'hls', 'Context': 'Streaming', 'MinSegments': 1, 'BreakOnNonKeyFrames': True}],
    'SubtitleProfiles': [{'Format': kind, 'Method': 'External'} for kind in ('vtt', 'srt')],
}


def playback_info(provider, item, user, token, **selection):
    data = provider.api('POST', f'/Items/{item}/PlaybackInfo?' + urlencode({'userId': user}), {
        'UserId': user, **({'IsPlayback': True} if provider.kind == 'emby' else {}),
        'StartTimeTicks': 0, 'MaxStreamingBitrate': 120000000,
        'EnableDirectPlay': False, 'EnableDirectStream': False, 'EnableTranscoding': True,
        'AllowVideoStreamCopy': False, 'AllowAudioStreamCopy': False, 'DeviceProfile': PROFILE, **selection,
    }, token)
    sources = data.get('MediaSources', [])
    if len(sources) != 1 or data.get('ErrorCode'):
        raise RuntimeError(f'{provider.kind}: expected a single eligible playback source')
    return data['PlaySessionId'], sources[0]


def query_values(url, name):
    return [value for key, value in parse_qsl(urlsplit(url).query) if key.lower() == name.lower()]


def without_query(url, name):
    parts = urlsplit(url)
    pairs = [(key, val) for key, val in parse_qsl(parts.query) if key.lower() != name.lower()]
    return urlunsplit(parts._replace(query=urlencode(pairs)))


def describe_url(url, device_id):
    return {'playlist': urlsplit(url).path.rsplit('/', 1)[-1],
             'AudioStreamIndex': query_values(url, 'AudioStreamIndex'),
             'SubtitleStreamIndex': query_values(url, 'SubtitleStreamIndex'),
             'SubtitleMethod': query_values(url, 'SubtitleMethod'),
             'hasMediaSourceId': bool(query_values(url, 'MediaSourceId') or query_values(url, 'MediaSourceID')),
             'hasPlaySessionId': bool(query_values(url, 'PlaySessionId')),
             'hasDeviceId': bool(query_values(url, 'DeviceId')),
             'deviceIdMatches': query_values(url, 'DeviceId') == [device_id],
             'queryKeys': sorted(parse_qs(urlsplit(url).query)) }


def decode_tone(media):
    audio = subprocess.run([*FFMPEG, '-hide_banner', '-loglevel', 'error', '-i', 'pipe:0', '-t', '1',
                            '-map', '0:a:0', '-ac', '1', '-ar', '8000', '-c:a', 'pcm_s16le', '-f', 's16le', 'pipe:1'],
                           input=media, stdout=subprocess.PIPE, check=True).stdout
    samples = array.array('h', audio)
    if sys.byteorder != 'little':
        samples.byteswap()
    if len(samples) < 2000:
        raise RuntimeError('Too little decoded PCM to identify the fixture tone')
    def strength(hz):
        omega = 2 * math.pi * hz / 8000
        return math.hypot(sum(x * math.cos(i * omega) for i, x in enumerate(samples)),
                          sum(x * math.sin(i * omega) for i, x in enumerate(samples)))
    scores = {hz: strength(hz) for hz in TONES}
    found = max(scores, key=scores.get)
    if scores[found] < scores[min(scores, key=scores.get)] * 10 or scores[found] < 10000:
        raise RuntimeError('Decoded PCM did not contain a distinguishable fixture tone')
    return found


def hls_segment(provider, transcoding, token):
    # Emby may return /Videos/... relative to /emby, unlike an origin-root URI.
    url = transcoding if urlsplit(transcoding).scheme else (
        provider.origin + transcoding if transcoding.lower().startswith('/emby/') else provider.base + '/' + transcoding.lstrip('/'))
    playlists = []
    subtitle_rendition = False
    for _ in range(4):
        manifest = provider.request('GET', url, None, token).decode('utf-8-sig')
        if not manifest.startswith('#EXTM3U'):
            raise RuntimeError('Expected HLS manifest')
        # Avoid printing capabilities, full URLs, IDs, or credentials.
        playlists.append(describe_url(url, provider.device_id))
        subtitle_rendition |= any(line.startswith('#EXT-X-MEDIA:') and 'TYPE=SUBTITLES' in line
                                  for line in manifest.splitlines())
        child = next(line.strip() for line in manifest.splitlines() if line.strip() and not line.startswith('#'))
        if '#EXT-X-STREAM-INF' in manifest:
            url = urljoin(url, child)
        else:
            segment = provider.request('GET', urljoin(url, child), None, token)
            return segment, {'manifests': playlists, 'segmentBytes': len(segment), 'subtitleRendition': subtitle_rendition}
    raise RuntimeError('Expected HLS media playlist')


def hls_tone(provider, transcoding, token):
    segment, result = hls_segment(provider, transcoding, token)
    return {**result, 'decodedHz': decode_tone(segment)}


def frame_hash(segment):
    return subprocess.check_output([*FFMPEG, '-v', 'error', '-i', 'pipe:0', '-map', '0:v:0',
                                    '-ss', '1', '-frames:v', '10', '-f', 'hash', 'pipe:1'], input=segment).decode().strip()


def subtitle_cases(provider, item, source_id, stream, token):
    index, result = stream['Index'], {}
    for name, path in {
        'source-vtt': f'/Videos/{item}/{source_id}/Subtitles/{index}/0/Stream.vtt?CopyTimestamps=true',
        'source-srt': f'/Videos/{item}/{source_id}/Subtitles/{index}/0/Stream.srt?CopyTimestamps=true',
        'no-source-vtt': f'/Videos/{item}/Subtitles/{index}/0/Stream.vtt',
        'negative-vtt': f'/Videos/{item}/{source_id}/Subtitles/-1/0/Stream.vtt?CopyTimestamps=true',
    }.items():
        try:
            payload = provider.request('GET', path, None, token)
            result[name] = {'http': 200, 'marker': MARKER.encode() in payload, 'vtt': payload.startswith(b'WEBVTT')}
        except HTTPError as error:
            result[name] = {'http': error.code}
    return result


def stop(provider, item, source_id, session, token):
    # Stop only the session negotiated by this probe and never an existing one.
    provider.api('POST', '/Sessions/Playing/Stopped', {'ItemId': item, 'MediaSourceId': source_id,
                                                       'PlaySessionId': session, 'PositionTicks': 0}, token)


def verify_jellyfin_subtitle_sentinel(provider, item, user, token, source_id, audio_index, subtitle_index):
    # Jellyfin sends SubtitleMethod=Encode for a pinned source with -1, but no
    # SubtitleStreamIndex. Compare actual frames against both controls. Each
    # variant needs a fresh playback session to avoid HLS cache contamination.
    hashes = {}
    for name, url_index, method in (('negotiated', None, None), ('forced-off', -1, 'Drop'),
                                    ('intentional-burn', subtitle_index, 'Encode')):
        session, source = playback_info(provider, item, user, token, MediaSourceId=source_id,
                                        AudioStreamIndex=audio_index, SubtitleStreamIndex=-1)
        try:
            url = source['TranscodingUrl']
            if method is not None:
                parts = urlsplit(without_query(without_query(url, 'SubtitleStreamIndex'), 'SubtitleMethod'))
                query = parse_qsl(parts.query) + [('SubtitleStreamIndex', url_index), ('SubtitleMethod', method)]
                url = urlunsplit(parts._replace(query=urlencode(query)))
            segment, _ = hls_segment(provider, url, token)
            hashes[name] = frame_hash(segment)
        finally:
            stop(provider, item, source_id, session, token)
    print(json.dumps({'provider': provider.kind, 'experiment': 'decoded frame subtitle burn-in controls',
                      'frameHashes': hashes}), flush=True)
    assert hashes['negotiated'] == hashes['forced-off'] != hashes['intentional-burn'], 'Subtitle burn-in comparison failed'


def probe(provider):
    user, token = provider.auth('viewer')
    item = quote(provider.find_item(user, token)['Id'], safe='')
    version = provider.api('GET', '/System/Info/Public')['Version']
    initial_session, source = playback_info(provider, item, user, token)
    source_id = source['Id']
    stop(provider, item, source_id, initial_session, token)
    streams = source['MediaStreams']
    audio = [stream for stream in streams if stream['Type'] == 'Audio']
    subtitle, = [stream for stream in streams if stream['Type'] == 'Subtitle' and not stream.get('IsExternal')]
    assert [stream['Title'] for stream in audio] == [f'Probe {hz} Hz' for hz in TONES]
    subtitle_result = subtitle_cases(provider, item, quote(source_id, safe=''), subtitle, token)
    print(json.dumps({'provider': provider.kind, 'version': version, 'streams': [
        {key: stream.get(key) for key in ('Index', 'Type', 'Title', 'Codec', 'IsDefault', 'IsForced', 'IsExternal', 'DeliveryMethod')}
        for stream in streams], 'defaultAudioIndex': source.get('DefaultAudioStreamIndex'),
        'defaultSubtitleIndex': source.get('DefaultSubtitleStreamIndex'), 'subtitleRoutes': subtitle_result}), flush=True)
    assert subtitle_result['source-vtt'].get('marker'), f'{provider.kind}: embedded subtitle not extracted'
    for stream, expected in zip(audio, TONES, strict=True):
        index = stream['Index']
        for requested_subtitle in ([None, subtitle['Index'], -1] if expected == TONES[-1] else [-1]):
            session, selected = playback_info(provider, item, user, token, MediaSourceId=source_id, AudioStreamIndex=index,
                                              **({} if requested_subtitle is None else {'SubtitleStreamIndex': requested_subtitle}))
            try:
                assert selected['Id'] == source_id
                url = selected['TranscodingUrl']
                result = {'provider': provider.kind, 'requestedAudioIndex': index, 'expectedHz': expected,
                          'requestedSubtitleIndex': requested_subtitle, 'responseDefaultAudioIndex': selected.get('DefaultAudioStreamIndex'),
                          'responseDefaultSubtitleIndex': selected.get('DefaultSubtitleStreamIndex'),
                          'embeddedDeliveryMethod': next(s for s in selected['MediaStreams'] if s['Index'] == subtitle['Index']).get('DeliveryMethod'),
                          'negotiated': hls_tone(provider, url, token)}
                print(json.dumps(result), flush=True)
                assert query_values(url, 'AudioStreamIndex') == [str(index)], f'{provider.kind}: missing/mismatched HLS audio index'
                actual = result['negotiated']['decodedHz']
                if actual != expected:
                    raise RuntimeError(f'{provider.kind}: HLS delivered {actual} Hz instead of {expected} Hz')
            finally:
                stop(provider, item, source_id, session, token)

    # A separate session isolates the missing-index experiment from the positive
    # cases. The first manifest fetched can otherwise determine the audio of
    # later requests in the same session, even when they carry an explicit index.
    alternate = audio[-1]['Index']
    session, selected = playback_info(provider, item, user, token, MediaSourceId=source_id,
                                      AudioStreamIndex=alternate, SubtitleStreamIndex=-1)
    try:
        url = selected['TranscodingUrl']
        cold = hls_tone(provider, without_query(url, 'AudioStreamIndex'), token)
        print(json.dumps({'provider': provider.kind, 'experiment': 'first HLS request omits AudioStreamIndex',
                          'requestedAudioIndex': alternate, 'responseDefaultAudioIndex': selected.get('DefaultAudioStreamIndex'),
                          'expectedExplicitHz': TONES[-1], 'withoutAudioIndex': cold}), flush=True)
    finally:
        stop(provider, item, source_id, session, token)
    if provider.kind == 'jellyfin':
        verify_jellyfin_subtitle_sentinel(provider, item, user, token, source_id, alternate, subtitle['Index'])


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument('--prepare', action='store_true', help='generate/import fixture and scan test libraries')
    mode.add_argument('--smoke-config', action='store_true', help='write ignored Playwright fixture configuration')
    mode.add_argument('--decode-segment', action='store_true', help='identify fixture tone in an MPEG-TS segment read from stdin')
    ap.add_argument('--docker-urls', action='store_true', help='use container DNS in the Playwright config')
    args = ap.parse_args()
    if args.docker_urls and not args.smoke_config:
        ap.error('--docker-urls requires --smoke-config')
    if args.decode_segment:
        print(decode_tone(sys.stdin.buffer.read()))
        return
    providers = [Provider(kind) for kind in TYPES]
    if args.prepare:
        prepare(providers)
    elif args.smoke_config:
        report_config(providers, args.docker_urls)
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=len(providers)) as pool:
            list(pool.map(probe, providers))


if __name__ == '__main__':
    try:
        main()
    except HTTPError as error:
        sys.exit(f'Fixture request failed: HTTP {error.code} ({urlsplit(error.url).path})')

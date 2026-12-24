import 'package:sakuga_media/data/dlna/dlna_client.dart';
import 'package:sakuga_media/data/dlna/dlna_discovery.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:test/test.dart';

void main() {
  group('DLNA time formatting and parsing', () {
    test('formats durations as HH:MM:SS', () {
      expect(formatDlnaTime(Duration.zero), '00:00:00');
      expect(
        formatDlnaTime(const Duration(hours: 1, minutes: 5, seconds: 9)),
        '01:05:09',
      );
      expect(formatDlnaTime(const Duration(seconds: -10)), '00:00:00');
    });

    test('parses standard and fractional UPnP time strings', () {
      expect(
        parseDlnaTime('00:24:20'),
        const Duration(minutes: 24, seconds: 20),
      );
      expect(
        parseDlnaTime('1:02:03.450'),
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 450),
      );
      expect(parseDlnaTime('NOT_IMPLEMENTED'), Duration.zero);
      expect(parseDlnaTime(''), Duration.zero);
      expect(parseDlnaTime(null), Duration.zero);
    });
  });

  group('SSDP & Device Description parsing', () {
    test('parses SSDP M-SEARCH response headers case-insensitively', () {
      const raw =
          'HTTP/1.1 200 OK\r\n'
          'CACHE-CONTROL: max-age=1800\r\n'
          'location: http://192.168.1.108:8200/desc.xml\r\n'
          'ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
          'USN: uuid:tv-1234::urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
          '\r\n';
      final parsed = parseSsdpResponse(raw);
      expect(parsed.location, 'http://192.168.1.108:8200/desc.xml');
      expect(parsed.st, 'urn:schemas-upnp-org:device:MediaRenderer:1');
      expect(parsed.usn, contains('uuid:tv-1234'));
    });

    test('parses device XML with AVTransport and RenderingControl', () {
      const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <friendlyName>Living Room Bravia XR</friendlyName>
    <manufacturer>Sony</manufacturer>
    <modelName>XR-65A80L</modelName>
    <UDN>uuid:sony-bravia-01</UDN>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
        <controlURL>/upnp/control/AVTransport1</controlURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
        <controlURL>upnp/control/RenderingControl1</controlURL>
      </service>
    </serviceList>
  </device>
</root>
''';
      final location = Uri.parse('http://192.168.1.108:52323/dmr/desc.xml');
      final device = parseDeviceDescriptionXml(xml, location);
      expect(device, isNotNull);
      expect(device!.udn, 'uuid:sony-bravia-01');
      expect(device.friendlyName, 'Living Room Bravia XR');
      expect(device.host, '192.168.1.108');
      expect(
        device.avTransportControlUrl.toString(),
        'http://192.168.1.108:52323/upnp/control/AVTransport1',
      );
      expect(
        device.renderingControlUrl.toString(),
        'http://192.168.1.108:52323/dmr/upnp/control/RenderingControl1',
      );
      expect(device.supportsVolume, isTrue);
    });

    test('returns null when device lacks AVTransport service', () {
      const xml = '''
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <friendlyName>Router</friendlyName>
    <UDN>uuid:router-1</UDN>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>
        <controlURL>/ctl/IPConn</controlURL>
      </service>
    </serviceList>
  </device>
</root>
''';
      expect(
        parseDeviceDescriptionXml(xml, Uri.parse('http://192.168.1.1/root.xml')),
        isNull,
      );
    });
  });

  group('DIDL-Lite builder', () {
    test('builds valid XML with escaped title and external subtitle fields', () {
      final didl = buildDidlLiteXml(
        Uri.parse('http://192.168.1.50:9000/tok/ep01.mkv'),
        const DlnaMetadata(
          title: 'Frieren & Friends <S01E08>',
          mimeType: 'video/x-matroska',
          subtitleUrl: 'http://192.168.1.50:9000/tok/subtitle.srt',
          duration: Duration(minutes: 24, seconds: 20),
        ),
      );
      expect(didl, contains('Frieren &amp; Friends &lt;S01E08'));
      expect(didl, contains('video/x-matroska'));
      expect(didl, contains('sec:CaptionInfoEx'));
      expect(didl, contains('pv:subtitleFileUri'));
      expect(didl, contains('http://192.168.1.50:9000/tok/subtitle.srt'));
      expect(didl, contains('duration="00:24:20"'));
    });
  });

  group('Subnet IPv4 selector', () {
    test('prefers physical LAN interface sharing /24 over docker/VPN', () {
      final picked = selectLocalIpv4ForTarget('192.168.1.108', const [
        (name: 'docker0', addresses: ['172.17.0.1']),
        (name: 'tailscale0', addresses: ['100.64.0.5']),
        (name: 'en0', addresses: ['192.168.1.50']),
        (name: 'en1', addresses: ['10.0.0.12']),
      ]);
      expect(picked, '192.168.1.50');
    });

    test('skips loopback, link-local, and Clash 198.18.0.0/15 fake-ip TUN', () {
      final picked = selectLocalIpv4ForTarget('192.168.50.10', const [
        (name: 'lo', addresses: ['127.0.0.1']),
        (name: 'awdl0', addresses: ['169.254.12.34']),
        (name: 'Meta', addresses: ['198.18.0.1']),
        (name: 'wlan0', addresses: ['192.168.50.42']),
      ]);
      expect(picked, '192.168.50.42');
    });
  });

  group('DlnaClient SOAP actions', () {
    final device = DlnaDevice(
      udn: 'uuid:tv-1',
      friendlyName: 'Test TV',
      location: Uri.parse('http://192.168.1.108:8080/desc.xml'),
      avTransportControlUrl: Uri.parse('http://192.168.1.108:8080/avt'),
      renderingControlUrl: Uri.parse('http://192.168.1.108:8080/rc'),
    );

    test('sends SetAVTransportURI, Play, Seek and parses Position/Transport/Volume', () async {
      final calls = <({Uri url, String action, String body})>[];
      final client = DlnaClient(
        transport: ({required controlUrl, required soapAction, required body}) async {
          calls.add((url: controlUrl, action: soapAction, body: body));
          if (soapAction.contains('#GetPositionInfo')) {
            return (
              statusCode: 200,
              body: '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
  <s:Body>
    <u:GetPositionInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
      <TrackDuration>00:24:20</TrackDuration>
      <RelTime>00:09:15</RelTime>
      <TrackURI>http://192.168.1.50/ep.mkv</TrackURI>
    </u:GetPositionInfoResponse>
  </s:Body>
</s:Envelope>''',
            );
          }
          if (soapAction.contains('#GetTransportInfo')) {
            return (
              statusCode: 200,
              body: '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
  <s:Body>
    <u:GetTransportInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
      <CurrentTransportState>PLAYING</CurrentTransportState>
    </u:GetTransportInfoResponse>
  </s:Body>
</s:Envelope>''',
            );
          }
          if (soapAction.contains('#GetVolume')) {
            return (
              statusCode: 200,
              body: '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
  <s:Body>
    <u:GetVolumeResponse xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">
      <CurrentVolume>42</CurrentVolume>
    </u:GetVolumeResponse>
  </s:Body>
</s:Envelope>''',
            );
          }
          if (soapAction.contains('#GetMute')) {
            return (
              statusCode: 200,
              body: '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
  <s:Body>
    <u:GetMuteResponse xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">
      <CurrentMute>1</CurrentMute>
    </u:GetMuteResponse>
  </s:Body>
</s:Envelope>''',
            );
          }
          return (statusCode: 200, body: '<ok/>');
        },
      );

      await client.setAvTransportUri(
        device,
        Uri.parse('http://192.168.1.50/ep.mkv'),
        metadata: const DlnaMetadata(title: 'Episode 8'),
      );
      await client.play(device);
      await client.seek(device, const Duration(minutes: 5, seconds: 10));
      final pos = await client.getPositionInfo(device);
      final state = await client.getTransportInfo(device);
      final vol = await client.getVolume(device);
      final muted = await client.getMute(device);
      await client.setVolume(device, 65);
      await client.setMute(device, false);

      expect(calls[0].action, '"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI"');
      expect(calls[2].body, contains('<Target>00:05:10</Target>'));
      expect(pos.position, const Duration(minutes: 9, seconds: 15));
      expect(pos.duration, const Duration(minutes: 24, seconds: 20));
      expect(state, DlnaTransportState.playing);
      expect(vol, 42);
      expect(muted, isTrue);
      expect(calls[7].body, contains('<DesiredVolume>65</DesiredVolume>'));
      expect(calls[8].body, contains('<DesiredMute>0</DesiredMute>'));
    });

    test('throws DlnaException with parsed UPnP SOAP fault details', () async {
      final client = DlnaClient(
        transport: ({required controlUrl, required soapAction, required body}) async => (
          statusCode: 500,
          body: '''
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
  <s:Body>
    <s:Fault>
      <detail>
        <UPnPError xmlns="urn:schemas-upnp-org:control-1-0">
          <errorCode>701</errorCode>
          <errorDescription>Transition not available</errorDescription>
        </UPnPError>
      </detail>
    </s:Fault>
  </s:Body>
</s:Envelope>''',
        ),
      );

      await expectLater(
        () => client.pause(device),
        throwsA(
          isA<DlnaException>()
              .having((e) => e.faultCode, 'faultCode', '701')
              .having(
                (e) => e.faultDescription,
                'faultDescription',
                'Transition not available',
              ),
        ),
      );
    });
  });
}

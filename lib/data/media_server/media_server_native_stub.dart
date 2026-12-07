import 'media_server_client.dart';
import 'server_probe.dart';
import 'server_profile.dart';

MediaServerClient createClient(ServerProfile server) =>
    throw UnsupportedError('The Web client requires a gateway');

ServerProbe createProbe(MediaServerType type) =>
    throw UnsupportedError('The Web client requires a gateway');

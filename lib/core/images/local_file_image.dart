import 'package:flutter/widgets.dart';

import 'local_file_image_stub.dart'
    if (dart.library.io) 'local_file_image_io.dart'
    as impl;

/// Returns a [FileImage] provider when [url] is a `file://` URI on IO
/// platforms, or `null` otherwise (and always `null` on Web).
ImageProvider? localFileImageProvider(String url) =>
    impl.localFileImageProvider(url);

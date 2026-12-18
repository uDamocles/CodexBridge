import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'external_link_stub.dart'
    if (dart.library.io) 'external_link_io.dart'
    as fallback;

Future<bool> openConversationLink(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !((const ['https', 'http'].contains(uri.scheme) && uri.host.isNotEmpty) ||
          uri.scheme == 'mailto')) {
    return false;
  }
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on MissingPluginException {
    return fallback.openDesktopLink(uri);
  } on PlatformException catch (error) {
    if (error.code != 'channel-error') rethrow;
    return fallback.openDesktopLink(uri);
  }
}

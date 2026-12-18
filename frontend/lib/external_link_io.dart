import 'dart:io';

// A desktop debug window may outlive a plugin addition during hot reload.
// The system opener keeps links usable until the next complete native build.
Future<bool> openDesktopLink(Uri uri) async {
  if (!Platform.isMacOS) return false;
  try {
    // Arguments are passed directly; URL contents are never interpreted by a shell.
    return (await Process.run('/usr/bin/open', [uri.toString()])).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

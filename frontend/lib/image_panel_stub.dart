import 'models.dart';

bool get usesMacImagePanel => false;
Future<List<PromptImage>> pickMacImages() =>
    throw UnsupportedError('macOS only');

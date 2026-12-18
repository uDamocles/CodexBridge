import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:codex_bridge/clipboard_macos.dart';
import 'package:codex_bridge/image_panel_macos.dart';
import 'package:codex_bridge/prompt_image_picker.dart';
import 'package:codex_bridge/prompt_input.dart';
import 'package:codex_bridge/prompt_clipboard.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:codex_bridge/conversation_activity.dart';
import 'package:codex_bridge/bridge_controller.dart';
import 'package:codex_bridge/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show DashboardTestController, testConnection;

final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class ImageController extends DashboardTestController {
  ImageController(ProjectRuntime runtime)
    : super(testConnections: [testConnection], testConversations: [runtime]);
  List<PromptImage> sentImages = [];
  int sends = 0;
  @override
  Future<void> sendPrompt(
    String id,
    String text, {
    List<PromptImage> images = const [],
  }) async {
    sentPrompt = text;
    sentImages = images;
    sends++;
  }
}

class TestImagePicker implements PromptImagePicker {
  File? selection;
  List<PromptImage>? batch;
  Future<List<PromptImage>>? pending;

  @override
  Future<List<PromptImage>> pick() => pending = _read();

  Future<List<PromptImage>> _read() async {
    if (batch != null) return batch!;
    final file = selection;
    return file == null ? [] : [await readSelectedImage(file)];
  }
}

void main() {
  Future<void> paste(WidgetTester tester) async {
    final modifier = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
  }

  Future<void> mount(
    WidgetTester tester,
    TextEditingController controller, {
    required VoidCallback send,
    PromptClipboard? clipboard,
    ValueChanged<PromptImage>? image,
    bool enabled = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PromptInput(
            controller: controller,
            enabled: enabled,
            onSend: send,
            clipboard:
                clipboard ?? PromptClipboard(readBytes: () async => null),
            onPasteImage: image,
          ),
        ),
      ),
    );
    if (enabled) await tester.tap(find.byType(TextField));
  }

  testWidgets(
    'Enter submits, Shift+Enter inserts a newline, held Enter sends once',
    (tester) async {
      final controller = TextEditingController(text: 'Hello');
      addTearDown(controller.dispose);
      var sends = 0;
      await mount(
        tester,
        controller,
        send: () {
          sends++;
        },
      );
      controller.selection = const TextSelection.collapsed(offset: 5);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sends, 1);
      expect(controller.text, 'Hello');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(controller.text, 'Hello\n');
      expect(sends, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.numpadEnter);
      expect(sends, 2);
      expect(controller.text, 'Hello\n');
    },
  );

  testWidgets(
    'Shift+Enter replaces the selection and IME Enter does not submit',
    (tester) async {
      final controller = TextEditingController(text: 'abcDEFghi');
      addTearDown(controller.dispose);
      var sends = 0;
      await mount(
        tester,
        controller,
        send: () {
          sends++;
        },
      );
      controller.selection = const TextSelection(
        baseOffset: 3,
        extentOffset: 6,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(controller.text, 'abc\nghi');
      expect(controller.selection.baseOffset, 4);
      controller.value = const TextEditingValue(
        text: 'にほん',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sends, 0);
      await mount(
        tester,
        controller,
        send: () {
          sends++;
        },
        enabled: false,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sends, 0);
    },
  );

  testWidgets('soft keyboard send submits', (tester) async {
    final controller = TextEditingController(text: 'Message');
    addTearDown(controller.dispose);
    var sends = 0;
    await mount(
      tester,
      controller,
      send: () {
        sends++;
      },
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    expect(sends, 1);
  });

  testWidgets(
    'paste attaches an image while preserving draft and selection',
    (tester) async {
      final controller = TextEditingController(text: 'Keep my draft');
      addTearDown(controller.dispose);
      PromptImage? image;
      var sends = 0;
      await mount(
        tester,
        controller,
        send: () {
          sends++;
        },
        clipboard: PromptClipboard(readBytes: () async => png),
        image: (value) {
          image = value;
        },
      );
      controller.selection = const TextSelection.collapsed(offset: 4);
      await paste(tester);
      expect(image?.bytes, orderedEquals(png));
      expect(image?.mimeType, 'image/png');
      expect(controller.text, 'Keep my draft');
      expect(controller.selection.baseOffset, 4);
      expect(sends, 0);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  const fixture = String.fromEnvironment('BRIDGE_CLIPBOARD_FIXTURE');
  if (Platform.isMacOS && fixture.isNotEmpty) {
    testWidgets(
      'Command+V reads a TIFF screenshot through AppKit',
      (tester) async {
        final library = ffi.DynamicLibrary.open(fixture);
        final board = library
            .lookupFunction<
              ffi.Pointer<ffi.Void> Function(ffi.Int32),
              ffi.Pointer<ffi.Void> Function(int)
            >('bridge_clipboard_fixture')(1);
        final release = library
            .lookupFunction<
              ffi.Void Function(ffi.Pointer<ffi.Void>),
              void Function(ffi.Pointer<ffi.Void>)
            >('bridge_clipboard_fixture_release');
        addTearDown(() => release(board));
        final controller = TextEditingController(text: 'Draft');
        addTearDown(controller.dispose);
        final images = <PromptImage>[];
        await mount(
          tester,
          controller,
          send: () {},
          image: images.add,
          clipboard: PromptClipboard(
            readBytes: () async => readMacClipboardImage(pasteboard: board),
          ),
        );
        await paste(tester);
        expect(images.single.bytes.take(8), orderedEquals(png.take(8)));
        expect(controller.text, 'Draft');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'attach reads a local image, preserves it on cancellation and rejects oversized files',
    (tester) async {
      final runtime =
          ProjectRuntime(
              runtimeId: 'bridge::select',
              connectionId: 'bridge',
              config: testConnection,
              projectName: 'Sample',
              sessionId: 'select',
            )
            ..connected = true
            ..loading = false;
      final controller = ImageController(runtime);
      addTearDown(controller.dispose);
      final directory = Directory.systemTemp.createTempSync('bridge-image-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final picker = TestImagePicker()
        ..selection = File('${directory.path}/capture été.png')
        ..selection!.writeAsBytesSync(png);
      await tester.pumpWidget(
        MaterialApp(
          home: ProjectPage(
            controller: controller,
            projectId: runtime.runtimeId,
            imagePicker: picker,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Draft');
      Future<void> attach() async {
        await tester.runAsync(() async {
          await tester.tap(find.byIcon(Icons.attach_file_rounded));
          try {
            await picker.pending;
          } on PromptImageTooLarge {
            // ProjectPage should show the localized error and keep the draft.
          }
        });
        await tester.pumpAndSettle();
      }

      await attach();
      expect(find.text('capture été.png'), findsOneWidget);
      picker.selection = null;
      await attach();
      expect(find.text('capture été.png'), findsOneWidget);
      picker.selection = File('${directory.path}/large.png')
        ..writeAsBytesSync(Uint8List(maxPromptImageBytes + 1));
      await attach();
      expect(find.textContaining('dépasse 8 Mo'), findsOneWidget);
      expect(find.text('capture été.png'), findsOneWidget);
      expect(find.text('Draft'), findsOneWidget);
      expect(controller.sends, 0);
    },
  );

  testWidgets(
    'picker and repeated pastes accumulate, removal only affects one image',
    (tester) async {
      final runtime =
          ProjectRuntime(
              runtimeId: 'bridge::many',
              connectionId: 'bridge',
              config: testConnection,
              projectName: 'Sample',
              sessionId: 'many',
            )
            ..connected = true
            ..loading = false;
      final controller = ImageController(runtime);
      addTearDown(controller.dispose);
      final picker = TestImagePicker()
        ..batch = [
          for (final name in ['first.png', 'second.png'])
            PromptImage(bytes: png, name: name, mimeType: 'image/png'),
        ];
      await tester.pumpWidget(
        MaterialApp(
          home: ProjectPage(
            controller: controller,
            projectId: runtime.runtimeId,
            imagePicker: picker,
            clipboard: PromptClipboard(readBytes: () async => png),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.attach_file_rounded));
      await tester.pumpAndSettle();
      final remove = find.byTooltip('Retirer l’image');
      expect(remove, findsNWidgets(2));
      await tester.tap(find.byType(TextField));
      await paste(tester);
      await paste(tester);
      await tester.pumpAndSettle();
      expect(remove, findsNWidgets(4));
      await tester.tap(remove.at(1));
      await tester.pumpAndSettle();
      expect(remove, findsNWidgets(3));
      picker.batch = List.filled(maxPromptImages, picker.batch!.first);
      await tester.tap(find.byIcon(Icons.attach_file_rounded));
      await tester.pumpAndSettle();
      expect(find.textContaining('Limite de 8 images'), findsOneWidget);
      expect(remove, findsNWidgets(3));
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(controller.sends, 1);
      expect(controller.sentPrompt, '');
      expect(controller.sentImages.map((i) => i.name), [
        'first.png',
        'clipboard.png',
        'clipboard.png',
      ]);
      expect(remove, findsNothing);
    },
  );

  testWidgets('plain text paste retains normal text editing behavior', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'abcdef');
    addTearDown(controller.dispose);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') return {'text': 'PASTE'};
        if (call.method == 'Clipboard.hasStrings') return {'value': true};
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await mount(tester, controller, send: () {});
    controller.selection = const TextSelection(baseOffset: 2, extentOffset: 4);
    await paste(tester);
    await tester.pump();
    expect(controller.text, 'abPASTEef');
    expect(controller.selection.baseOffset, 7);
  });

  testWidgets(
    'image-only context menu offers paste and oversize images preserve draft',
    (tester) async {
      final controller = TextEditingController(text: 'Draft');
      addTearDown(controller.dispose);
      PromptImage? image;
      var oversize = false;
      await mount(
        tester,
        controller,
        send: () {},
        clipboard: PromptClipboard(
          readBytes: () async =>
              oversize ? Uint8List(maxPromptImageBytes + 1) : png,
        ),
        image: (value) {
          image = value;
        },
      );
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      final menu =
          editable.widget.contextMenuBuilder!(
                tester.element(find.byType(EditableText)),
                editable,
              )
              as AdaptiveTextSelectionToolbar;
      menu.buttonItems!
          .firstWhere((item) => item.type == ContextMenuButtonType.paste)
          .onPressed!();
      await tester.pump();
      expect(image?.bytes, orderedEquals(png));
      expect(controller.text, 'Draft');
      oversize = true;
      image = null;
      await paste(tester);
      expect(image, isNull);
      expect(controller.text, 'Draft');
      expect(
        find.text(
          'Cette image dépasse 8 Mo. Choisissez une image plus légère.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('a pending image paste is cancelled by submit', (tester) async {
    final controller = TextEditingController(text: 'Send this');
    addTearDown(controller.dispose);
    final pending = Completer<Uint8List?>();
    PromptImage? image;
    var sends = 0;
    await mount(
      tester,
      controller,
      send: () {
        sends++;
      },
      clipboard: PromptClipboard(readBytes: () => pending.future),
      image: (value) {
        image = value;
      },
    );
    await paste(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    pending.complete(png);
    await tester.pump();
    expect(sends, 1);
    expect(image, isNull);
  });

  testWidgets(
    'pasted image previews, sends with Enter and activity sits above composer',
    (tester) async {
      final runtime =
          ProjectRuntime(
              runtimeId: 'bridge::clipboard',
              connectionId: 'bridge',
              config: testConnection,
              projectName: 'Sample',
              sessionId: 'clipboard',
            )
            ..connected = true
            ..loading = false
            ..turnInProgress = true;
      final controller = ImageController(runtime);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ProjectPage(
            controller: controller,
            projectId: runtime.runtimeId,
            clipboard: PromptClipboard(readBytes: () async => png),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectActivityDocked(tester);
      await tester.enterText(find.byType(TextField), 'Review this image');
      await paste(tester);
      await tester.pumpAndSettle();
      expect(find.text('clipboard.png'), findsOneWidget);
      expect(controller.sends, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.sends, 1);
      expect(controller.sentPrompt, 'Review this image');
      expect(controller.sentImages.single.bytes, orderedEquals(png));
      expect(find.text('clipboard.png'), findsNothing);
    },
  );
  testWidgets(
    'pasted image, reasoning and draft fit above the mobile keyboard',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 600);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(tester.view.reset);
      final runtime =
          ProjectRuntime(
              runtimeId: 'bridge::small',
              connectionId: 'bridge',
              config: testConnection,
              projectName: 'Sample',
              sessionId: 'small',
            )
            ..connected = true
            ..loading = false
            ..turnInProgress = true;
      runtime.events.add(
        BridgeEvent(
          sequence: 1,
          at: DateTime.utc(2026, 12, 16),
          kind: 'event',
          text: '',
          method: 'turn/plan/updated',
          data: {
            'plan': [
              {'step': 'Review image', 'status': 'inProgress'},
            ],
          },
        ),
      );
      final controller = ImageController(runtime);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ProjectPage(
            controller: controller,
            projectId: runtime.runtimeId,
            clipboard: PromptClipboard(readBytes: () async => png),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'First line\nSecond line\nThird line',
      );
      await paste(tester);
      await tester.pumpAndSettle();
      expect(find.text('clipboard.png'), findsOneWidget);
      expect(find.byType(ConversationActivity), findsOneWidget);
      expect(tester.takeException(), isNull);
      expectActivityDocked(tester);
      await tester.tap(find.byKey(const Key('conversation-detail-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Interrompre'));
      await tester.pumpAndSettle();
      expect(controller.interruptCalled, isTrue);
    },
  );
}

void expectActivityDocked(WidgetTester tester) {
  final finder = find.byKey(const Key('conversation-current-activity'));
  expect(tester.widget(finder), isA<ColoredBox>());
  final banner = tester.getRect(finder);
  final composer = tester.getRect(find.byType(PromptComposer));
  expect(banner.bottomLeft, composer.topLeft);
  expect(banner.bottomRight, composer.topRight);
}

// The box a question to the AI is written in (the chat's and Talk's): it
// grows a line at a time and then scrolls; expand opens the words full
// screen, from where they can be sent; send is faded while empty and
// turns to stop while an answer comes; nothing in it is autofilled.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/ai/composer.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    TextEditingController controller, {
    ValueChanged<String>? onSend,
    bool busy = false,
    VoidCallback? onStop,
    VoidCallback? onMic,
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: AiComposer(
              controller: controller,
              onSend: onSend ?? (_) {},
              busy: busy,
              onStop: onStop,
              onMic: onMic,
              hint: 'Ask anything',
            ),
          ),
        ),
      ),
    ));
    // A ring that turns for ever never settles.
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  double boxHeight(WidgetTester tester) => tester.getSize(find.byType(TextField)).height;

  testWidgets('it grows a line at a time up to six, then scrolls; the buttons stay inside it', (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    await pump(tester, c);
    final one = boxHeight(tester);
    await tester.enterText(find.byType(TextField), 'one\ntwo\nthree');
    await tester.pumpAndSettle();
    final three = boxHeight(tester);
    expect(three, greaterThan(one + 20));
    await tester.enterText(find.byType(TextField), List.generate(6, (i) => 'line $i').join('\n'));
    await tester.pumpAndSettle();
    final six = boxHeight(tester);
    await tester.enterText(find.byType(TextField), List.generate(14, (i) => 'line $i').join('\n'));
    await tester.pumpAndSettle();
    expect(boxHeight(tester), six, reason: 'past six lines it scrolls inside');
    // Send sits below the words, inside the same box.
    final field = tester.getRect(find.byType(TextField));
    final send = tester.getRect(find.byTooltip('Send'));
    expect(send.top, greaterThanOrEqualTo(field.bottom - 1));
    expect(send.right, lessThanOrEqualTo(field.right));
  });

  testWidgets('nothing is autofilled, and the keyboard is for writing', (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    await pump(tester, c);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.autofillHints, isNull);
    expect(field.keyboardType, TextInputType.multiline);
  });

  testWidgets('send is faded while empty, sends once there are words, and stops while busy', (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    final sent = <String>[];
    var stopped = 0;
    await pump(tester, c, onSend: sent.add);
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(sent, isEmpty, reason: 'nothing to send');

    await tester.enterText(find.byType(TextField), 'Who is Sunny?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(sent, ['Who is Sunny?']);

    await pump(tester, c, busy: true, onStop: () => stopped++);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    await tester.tap(find.byTooltip('Stop'));
    await tester.pump();
    expect(stopped, 1);

    // Busy with nothing to stop it: a ring, and no tap.
    await pump(tester, c, busy: true, onSend: sent.add, settle: false);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Send'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, hasLength(1));
  });

  testWidgets('the microphone only where there is dictation', (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    await pump(tester, c);
    expect(find.byTooltip('Speak'), findsNothing);
    var spoke = 0;
    await pump(tester, c, onMic: () => spoke++);
    await tester.tap(find.byTooltip('Speak'));
    await tester.pump();
    expect(spoke, 1);
  });

  testWidgets('expand shows at three lines and opens the words full screen; sent from there, it closes',
      (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    final sent = <String>[];
    await pump(tester, c, onSend: sent.add);
    await tester.enterText(find.byType(TextField), 'A short one');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Expand'), findsNothing);

    await tester.enterText(find.byType(TextField), 'first\nsecond\nthird');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Expand'), findsOneWidget);
    await tester.tap(find.byTooltip('Expand'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse'), findsOneWidget);
    // The same words, in the editor's own field (the box is under it).
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).expands, isTrue);
    expect(find.text('first\nsecond\nthird'), findsOneWidget);

    // Collapsed: back in the box, the words kept.
    await tester.tap(find.byTooltip('Collapse'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse'), findsNothing);
    expect(c.text, 'first\nsecond\nthird');

    // Written on full screen and sent from there: closed, and sent.
    await tester.tap(find.byTooltip('Expand'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'first\nsecond\nthird\nfourth');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse'), findsNothing);
    expect(sent, ['first\nsecond\nthird\nfourth']);
  });
}

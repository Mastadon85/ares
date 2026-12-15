import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

SavedConnection _conn() => SavedConnection(
  id: 'c1',
  label: 'Home',
  host: '10.0.0.5',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://10.0.0.5:9119',
  singleLogin: true,
  signInMethod: 'none',
);

List<Map<String, dynamic>> _tallHistory(int turns) => [
  for (var i = 0; i < turns; i++) ...[
    {'id': 'u$i', 'role': 'user', 'content': 'User prompt number $i'},
    {
      'id': 'a$i',
      'role': 'assistant',
      'content':
          'Assistant reply $i.\n\n'
          'Paragraph one for turn $i with enough vertical height to scroll.\n\n'
          'Paragraph two for turn $i.',
    },
  ],
];

StreamEvent _streamEvent(
  int seq,
  String type, [
  Map<String, dynamic>? payload,
]) => StreamEvent(
  type: type,
  data: payload ?? const <String, dynamic>{},
  sessionId: 'rt-scroll',
  seq: seq,
);

Future<({NextGenGateway gateway, NgChatController chat})> _pumpChat(
  WidgetTester tester, {
  required List<Map<String, dynamic>> history,
  Brightness brightness = Brightness.dark,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final gateway = NextGenGateway(_conn());
  final chat = NgChatController(gateway, sessionId: 's-scroll', title: 'Scroll')
    ..runtimeId = 'rt-scroll';
  if (history.isNotEmpty) {
    chat.debugApplyHistory(history);
  }
  addTearDown(chat.dispose);
  addTearDown(gateway.dispose);

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(brightness, NextGenLook.instance),
      home: NgScope(
        connManager: ConnectionManager(prefs),
        gateway: gateway,
        connections: [gateway.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: NgChatView(chat: chat, onOpenSidebar: () {}, onNewChat: () {}),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (gateway: gateway, chat: chat);
}

ScrollController _transcriptScroll(WidgetTester tester) {
  final list = tester.widget<ListView>(
    find.byKey(const ValueKey('ng-transcript')),
  );
  return list.controller!;
}

void main() {
  final buttonFinder = find.byKey(const ValueKey('ng-scroll-to-bottom'));
  Finder semanticsFinder() => find.bySemanticsLabel('Scroll to bottom');

  testWidgets('scroll-to-bottom button starts absent at bottom of tall chat', (
    tester,
  ) async {
    await _pumpChat(tester, history: _tallHistory(20));

    final controller = _transcriptScroll(tester);
    expect(controller.hasClients, isTrue);
    expect(controller.position.maxScrollExtent, greaterThan(600));
    // Reversed ListView: minScrollExtent (0.0) is the visual bottom / newest.
    expect(controller.offset, closeTo(controller.position.minScrollExtent, 1));
    expect(buttonFinder, findsNothing);
    expect(semanticsFinder(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'scrolling up beyond threshold shows >=48dp button above composer; tapping animates back to bottom and hides it',
    (tester) async {
      await _pumpChat(tester, history: _tallHistory(25));

      final controller = _transcriptScroll(tester);
      expect(controller.position.maxScrollExtent, greaterThan(800));
      expect(buttonFinder, findsNothing);

      // Small scroll within tolerance keeps button hidden.
      controller.jumpTo(80);
      await tester.pumpAndSettle();
      expect(buttonFinder, findsNothing);

      // Scroll up beyond threshold -> button appears.
      controller.jumpTo(500);
      await tester.pumpAndSettle();
      expect(buttonFinder, findsOneWidget);
      expect(semanticsFinder(), findsOneWidget);
      expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);

      // Touch target must be at least 48x48dp.
      final buttonSize = tester.getSize(buttonFinder);
      expect(buttonSize.width, greaterThanOrEqualTo(48));
      expect(buttonSize.height, greaterThanOrEqualTo(48));

      // Floating on the right side above the composer (never overlapping it).
      final buttonRect = tester.getRect(buttonFinder);
      final transcriptRect = tester.getRect(
        find.byKey(const ValueKey('ng-transcript')),
      );
      final composerRect = tester.getRect(
        find.byKey(const ValueKey('ng-composer-field')),
      );
      expect(buttonRect.bottom, lessThanOrEqualTo(transcriptRect.bottom));
      expect(buttonRect.bottom, lessThanOrEqualTo(composerRect.top));
      expect(buttonRect.center.dx, greaterThan(transcriptRect.center.dx));

      // Tapping animates back to the visual bottom (minScrollExtent == 0.0)
      // and hides the button once settled.
      await tester.tap(semanticsFinder());
      await tester.pumpAndSettle();

      expect(
        controller.offset,
        closeTo(controller.position.minScrollExtent, 1.0),
      );
      expect(buttonFinder, findsNothing);
      expect(semanticsFinder(), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'button stays hidden during tail-pinned streaming and works if scrolled up mid-stream',
    (tester) async {
      final fixture = await _pumpChat(tester, history: _tallHistory(20));
      final controller = _transcriptScroll(tester);

      // Start streaming while pinned at the bottom.
      fixture.gateway.debugEmit(_streamEvent(1, 'message.start'));
      fixture.gateway.debugEmit(
        _streamEvent(2, 'message.delta', {'text': 'Streaming line 1\n\n'}),
      );
      fixture.gateway.debugEmit(
        _streamEvent(3, 'message.delta', {'text': 'Streaming line 2\n\n'}),
      );
      // Use bounded pumps because the running status spinner animates.
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      expect(fixture.chat.running, isTrue);
      expect(
        controller.offset,
        closeTo(controller.position.minScrollExtent, 1.0),
      );
      expect(buttonFinder, findsNothing);

      // Scrolling up during streaming shows the button; tapping re-pins to tail.
      controller.jumpTo(500);
      await tester.pump(const Duration(milliseconds: 250));
      expect(buttonFinder, findsOneWidget);

      await tester.tap(buttonFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        controller.offset,
        closeTo(controller.position.minScrollExtent, 1.0),
      );
      expect(buttonFinder, findsNothing);

      fixture.gateway.debugEmit(_streamEvent(4, 'message.complete'));
      await tester.pumpAndSettle();
      expect(fixture.chat.running, isFalse);
      expect(buttonFinder, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dragging up to read history reveals button and tapping returns', (
    tester,
  ) async {
    await _pumpChat(tester, history: _tallHistory(25));

    final transcript = find.byKey(const ValueKey('ng-transcript'));
    final controller = _transcriptScroll(tester);
    expect(buttonFinder, findsNothing);

    // Drag downward on the reversed ListView to scroll up into older messages.
    await tester.drag(transcript, const Offset(0, 500));
    await tester.pumpAndSettle();

    expect(controller.offset, greaterThan(200));
    expect(buttonFinder, findsOneWidget);

    await tester.tap(buttonFinder);
    await tester.pumpAndSettle();

    expect(
      controller.offset,
      closeTo(controller.position.minScrollExtent, 1.0),
    );
    expect(buttonFinder, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('button is absent on an empty chat', (tester) async {
    await _pumpChat(tester, history: const []);
    expect(buttonFinder, findsNothing);
    expect(semanticsFinder(), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

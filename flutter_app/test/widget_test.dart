import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:randomdom_flutter/domain/models.dart';
import 'package:randomdom_flutter/domain/todo_models.dart';
import 'package:randomdom_flutter/domain/todo_sync.dart';
import 'package:randomdom_flutter/main.dart';
import 'package:randomdom_flutter/todo_screen.dart';

Future<void> pumpLoadedApp(WidgetTester tester) async {
  await tester.pumpWidget(const RandomDomApp());
  for (var attempt = 0; attempt < 20; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pumpAndSettle();
}

Future<void> waitForText(WidgetTester tester, String text) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    if (find.text(text).evaluate().isNotEmpty) return;
  }
}

void main() {
  testWidgets('App shell smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const RandomDomApp());

    expect(find.byType(MaterialApp), findsOneWidget);
  });

  testWidgets('Todo sync settings and manual sync update the list', (tester) async {
    var url = '';
    var token = '';
    final at = DateTime.utc(2024);
    await tester.pumpWidget(MaterialApp(
      home: TodoScreen(
        initialTodos: const [],
        categories: const [],
        syncUrl: '',
        syncToken: '',
        syncWifiOnly: false,
        onChanged: (_) async {},
        onConfigureSync: (value, secret, wifiOnly) async {
          url = value;
          token = secret;
        },
        onSync: () async => [
          TodoItem(id: 'remote', title: 'Synced task', category: 'work', createdAt: at, updatedAt: at),
        ],
      ),
    ));
    await tester.tap(find.byTooltip('Настройки синхронизации'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'https://example.com');
    await tester.enterText(find.byType(TextField).last, 'secret');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(url, 'https://example.com');
    expect(token, 'secret');
    await tester.tap(find.byTooltip('Синхронизировать'));
    await tester.pumpAndSettle();
    expect(find.text('Synced task'), findsOneWidget);
  });

  testWidgets('Android sync settings save and restore Wi-Fi-only toggle', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var wifiOnly = false;
    await tester.pumpWidget(MaterialApp(
      home: TodoScreen(
        initialTodos: const [],
        categories: const [],
        syncUrl: 'http://example.com',
        syncToken: 'secret',
        syncWifiOnly: false,
        onChanged: (_) async {},
        onConfigureSync: (_, _, value) async => wifiOnly = value,
        onSync: () async => [],
      ),
    ));
    await tester.tap(find.byTooltip('Настройки синхронизации'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await tester.tap(find.text('Только по Wi-Fi'));
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(wifiOnly, isFalse);
    await tester.tap(find.byTooltip('Настройки синхронизации'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await tester.tap(find.text('Только по Wi-Fi'));
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(wifiOnly, isTrue);
    await tester.tap(find.byTooltip('Настройки синхронизации'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Invalid saved sync URL opens settings and can be corrected', (tester) async {
    var url = 'bad url';
    var token = 'secret';
    await tester.pumpWidget(MaterialApp(
      home: TodoScreen(
        initialTodos: const [],
        categories: const [],
        syncUrl: url,
        syncToken: token,
        syncWifiOnly: false,
        onChanged: (_) async {},
        onConfigureSync: (value, secret, wifiOnly) async {
          url = value;
          token = secret;
        },
        onSync: () async {
          parseSyncSettings(url, token);
          return [];
        },
      ),
    ));
    await tester.tap(find.byTooltip('Синхронизировать'));
    await tester.pumpAndSettle();
    expect(find.text('Синхронизация'), findsOneWidget);
    expect(find.text('bad url'), findsOneWidget);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Синхронизация'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'http://192.168.1.125:8765');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(url, 'http://192.168.1.125:8765');
    await tester.tap(find.byTooltip('Синхронизировать'));
    await tester.pumpAndSettle();
    expect(find.text('Синхронизация завершена'), findsOneWidget);
  });

  testWidgets('Sync failures offer settings to correct the URL or key', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: TodoScreen(
        initialTodos: const [],
        categories: const [],
        syncUrl: 'http://example.com',
        syncToken: 'secret',
        syncWifiOnly: false,
        onChanged: (_) async {},
        onConfigureSync: (_, _, _) async {},
        onSync: () async => throw const HttpException('HTTP 401'),
      ),
    ));
    await tester.tap(find.byTooltip('Синхронизировать'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('Синхронизация'), findsOneWidget);
  });

  for (final startupBad in [false, true]) {
    testWidgets('Mood switch follows startup choice: ${startupBad ? 'bad' : 'good'}',
        (WidgetTester tester) async {
      final originalCwd = Directory.current.path;
      final tempDir = Directory.systemTemp.createTempSync('randomdom_mood_test_');
      Directory.current = tempDir.path;
      addTearDown(() async {
        tester.platformDispatcher.clearPlatformBrightnessTestValue();
        Directory.current = originalCwd;
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      File('${tempDir.path}${Platform.pathSeparator}config.json').writeAsStringSync(
        jsonEncode(
          RandomDomConfig(
            schemaVersion: 2,
            moodPolicy: MoodPolicy.defaultPolicy(),
            lists: {
              'main': RandomDomList(
                name: 'Основные дела',
                items: const [
                  RandomDomItem(
                    id: 'item_1',
                    type: ItemType.text,
                    value: 'Проверить почту',
                    weight: 1,
                    category: ItemCategory.serious,
                  ),
                ],
              ),
            },
          ).toJson(),
        ),
      );

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await pumpLoadedApp(tester);
      await tester.tap(find.text(startupBad ? 'Плохо' : 'Хорошо'));
      await tester.pumpAndSettle();

      Future<void> checkMood(bool bad, Brightness brightness) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpAndSettle();
        final seed = brightness == Brightness.light
            ? (bad ? Colors.green : Colors.orange)
            : (bad ? Colors.blue : Colors.lime);
        final scheme = Theme.of(tester.element(find.byType(AppBar))).colorScheme;
        expect(scheme, ColorScheme.fromSeed(seedColor: seed, brightness: brightness));
        expect(find.byIcon(bad ? Icons.mood_bad : Icons.mood), findsOneWidget);
        expect(find.text('Настроение: ${bad ? 'плохо' : 'хорошо'}'), findsWidgets);
        final button = tester.widget<FloatingActionButton>(
          find.byType(FloatingActionButton),
        );
        expect(button.backgroundColor, scheme.primary);
        expect(button.foregroundColor, scheme.onPrimary);
      }

      for (final brightness in [Brightness.light, Brightness.dark]) {
        await checkMood(startupBad, brightness);
        await tester.tap(find.byIcon(startupBad ? Icons.mood_bad : Icons.mood));
        await tester.pumpAndSettle();
        await checkMood(!startupBad, brightness);
        await tester.tap(find.byIcon(startupBad ? Icons.mood : Icons.mood_bad));
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('Can switch task list to circular chart view', (WidgetTester tester) async {
    final originalCwd = Directory.current.path;
    final tempDir = Directory.systemTemp.createTempSync('randomdom_chart_view_test_');
    Directory.current = tempDir.path;
    final configFile = File('${tempDir.path}${Platform.pathSeparator}config.json');
    addTearDown(() async {
      Directory.current = originalCwd;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    configFile.writeAsStringSync(
      jsonEncode(
        RandomDomConfig(
          schemaVersion: 2,
          moodPolicy: MoodPolicy.defaultPolicy(),
          lists: {
            'main': RandomDomList(
              name: 'Основные дела',
              items: const [
                RandomDomItem(
                  id: 'item_1',
                  type: ItemType.text,
                  value: 'Проверить почту',
                  weight: 2,
                  category: ItemCategory.serious,
                ),
                RandomDomItem(
                  id: 'item_2',
                  type: ItemType.text,
                  value: 'Отдохнуть',
                  weight: 1,
                  category: ItemCategory.fun,
                ),
              ],
            ),
          },
        ).toJson(),
      ),
    );

    await pumpLoadedApp(tester);

    await tester.tap(find.text('Хорошо'));
    await tester.pumpAndSettle();
    expect(find.text('Круговая диаграмма'), findsOneWidget);
    await tester.tap(find.text('Круговая диаграмма'));
    await tester.pumpAndSettle();

    expect(find.byType(CustomPaint), findsWidgets);
    expect(find.textContaining('Проверить почту'), findsOneWidget);
  });

  testWidgets('Chart items are sorted with serious tasks first, then fun tasks',
      (WidgetTester tester) async {
    final originalCwd = Directory.current.path;
    final tempDir = Directory.systemTemp.createTempSync('randomdom_chart_sort_test_');
    Directory.current = tempDir.path;
    final configFile = File('${tempDir.path}${Platform.pathSeparator}config.json');
    addTearDown(() async {
      Directory.current = originalCwd;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    // Create config with fun task first, then serious task
    // After sorting, serious should be displayed first
    configFile.writeAsStringSync(
      jsonEncode(
        RandomDomConfig(
          schemaVersion: 2,
          moodPolicy: MoodPolicy.defaultPolicy(),
          lists: {
            'main': RandomDomList(
              name: 'Основные дела',
              items: const [
                RandomDomItem(
                  id: 'item_1',
                  type: ItemType.text,
                  value: 'Отдохнуть',
                  weight: 1,
                  category: ItemCategory.fun,
                ),
                RandomDomItem(
                  id: 'item_2',
                  type: ItemType.text,
                  value: 'Проверить почту',
                  weight: 2,
                  category: ItemCategory.serious,
                ),
              ],
            ),
          },
        ).toJson(),
      ),
    );

    await pumpLoadedApp(tester);
    await tester.tap(find.text('Хорошо'));
    await tester.pumpAndSettle();

    expect(find.text('Круговая диаграмма'), findsOneWidget);
    await tester.tap(find.text('Круговая диаграмма'));
    await tester.pumpAndSettle();

    // After switching to chart view, the items should be sorted:
    // serious task (Проверить почту) should appear before fun task (Отдохнуть)
    final chipFinder = find.byType(Chip);
    expect(chipFinder, findsWidgets);

    // Find the text widgets for both items
    final seriousTaskFinder = find.textContaining('Проверить почту');
    final funTaskFinder = find.textContaining('Отдохнуть');

    expect(seriousTaskFinder, findsOneWidget);
    expect(funTaskFinder, findsOneWidget);

    // Verify that serious task appears before fun task in the widget tree
    final seriousTaskPosition = tester.getCenter(seriousTaskFinder);
    final funTaskPosition = tester.getCenter(funTaskFinder);

    expect(
      seriousTaskPosition.dy < funTaskPosition.dy ||
          (seriousTaskPosition.dy == funTaskPosition.dy &&
              seriousTaskPosition.dx < funTaskPosition.dx),
      isTrue,
      reason: 'Serious task should appear before fun task',
    );
  });

  testWidgets('Chart segment clicks adjust task weight by mouse button', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final originalCwd = Directory.current.path;
    final tempDir = Directory.systemTemp.createTempSync('randomdom_chart_click_test_');
    Directory.current = tempDir.path;
    final configFile = File('${tempDir.path}${Platform.pathSeparator}config.json');
    addTearDown(() async {
      Directory.current = originalCwd;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    configFile.writeAsStringSync(
      jsonEncode(
        RandomDomConfig(
          schemaVersion: 2,
          moodPolicy: MoodPolicy.defaultPolicy(),
          lists: {
            'main': RandomDomList(
              name: 'Основные дела',
              items: const [
                RandomDomItem(
                  id: 'item_1',
                  type: ItemType.text,
                  value: 'Проверить почту',
                  weight: 2,
                  category: ItemCategory.serious,
                ),
                RandomDomItem(
                  id: 'item_2',
                  type: ItemType.text,
                  value: 'Отдохнуть',
                  weight: 1,
                  category: ItemCategory.fun,
                ),
              ],
            ),
          },
        ).toJson(),
      ),
    );

    await pumpLoadedApp(tester);
    await tester.tap(find.text('Хорошо'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Круговая диаграмма'));
    await tester.pumpAndSettle();

    expect(find.text('Проверить почту (2.00)'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('task_distribution_chart')));
    await tester.pumpAndSettle();
    final chartCenter = tester.getCenter(find.byKey(const ValueKey('task_distribution_chart')));
    final secondaryClick = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    final chartPoint = chartCenter + const Offset(50, 0);
    await secondaryClick.addPointer(location: chartPoint);
    await secondaryClick.down(chartPoint);
    await secondaryClick.up();
    await waitForText(tester, 'Проверить почту (1.00)');

    expect(find.text('Проверить почту (1.00)'), findsOneWidget);

    final touchTap = await tester.createGesture(kind: PointerDeviceKind.touch);
    final touchPoint = chartCenter + const Offset(50, 0);
    await touchTap.addPointer(location: touchPoint);
    await touchTap.down(touchPoint);
    await touchTap.up();
    await waitForText(tester, 'Проверить почту (2.00)');

    expect(find.text('Проверить почту (2.00)'), findsOneWidget);
  });

  test('Task balance helper moves weight evenly between serious and fun tasks', () {
    final items = const [
      RandomDomItem(
        id: 'serious_1',
        type: ItemType.text,
        value: 'Проверить почту',
        weight: 2,
        category: ItemCategory.serious,
      ),
      RandomDomItem(
        id: 'serious_2',
        type: ItemType.text,
        value: 'Сделать план',
        weight: 2,
        category: ItemCategory.serious,
      ),
      RandomDomItem(
        id: 'fun_1',
        type: ItemType.text,
        value: 'Погулять',
        weight: 1,
        category: ItemCategory.fun,
      ),
      RandomDomItem(
        id: 'fun_2',
        type: ItemType.text,
        value: 'Послушать музыку',
        weight: 1,
        category: ItemCategory.fun,
      ),
    ];

    final balanced = TaskBalanceUtils.applyBalance(items, 0.0);
    final seriousWeights = balanced
        .where((item) => item.category == ItemCategory.serious)
        .map((item) => item.weight)
        .toList();
    final funWeights = balanced
        .where((item) => item.category == ItemCategory.fun)
        .map((item) => item.weight)
        .toList();

    expect(seriousWeights, everyElement(closeTo(1.5, 1e-6)));
    expect(funWeights, everyElement(closeTo(1.5, 1e-6)));
    expect(TaskBalanceUtils.itemBalance(balanced), closeTo(0.0, 1e-6));
  });

  test('Task balance helper redistributes residual weight when an item hits its bound', () {
    final items = const [
      RandomDomItem(
        id: 'serious_1',
        type: ItemType.text,
        value: 'Проверить почту',
        weight: 0.1,
        category: ItemCategory.serious,
      ),
      RandomDomItem(
        id: 'serious_2',
        type: ItemType.text,
        value: 'Сделать план',
        weight: 2,
        category: ItemCategory.serious,
      ),
      RandomDomItem(
        id: 'fun_1',
        type: ItemType.text,
        value: 'Погулять',
        weight: 1,
        category: ItemCategory.fun,
      ),
      RandomDomItem(
        id: 'fun_2',
        type: ItemType.text,
        value: 'Послушать музыку',
        weight: 1,
        category: ItemCategory.fun,
      ),
    ];

    final balanced = TaskBalanceUtils.applyBalance(items, 0.5);
    final seriousWeights = balanced
        .where((item) => item.category == ItemCategory.serious)
        .map((item) => item.weight)
        .toList();
    final funWeights = balanced
        .where((item) => item.category == ItemCategory.fun)
        .map((item) => item.weight)
        .toList();

    expect(seriousWeights.first, closeTo(0.1, 1e-6));
    expect(seriousWeights.last, closeTo(0.925, 1e-6));
    expect(funWeights, everyElement(closeTo(1.5375, 1e-6)));
    expect(
      balanced.fold<double>(0, (sum, item) => sum + item.weight),
      closeTo(items.fold<double>(0, (sum, item) => sum + item.weight), 1e-6),
    );
    expect(TaskBalanceUtils.itemBalance(balanced), closeTo(0.5, 1e-6));
  });
}

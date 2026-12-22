import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'domain/engine.dart';
import 'domain/executor.dart';
import 'domain/models.dart';
import 'domain/todo_logic.dart';
import 'domain/todo_models.dart';
import 'domain/todo_sync.dart';
import 'todo_screen.dart';

class _InstalledAndroidApp {
  const _InstalledAndroidApp({
    required this.appName,
    required this.packageName,
  });

  final String appName;
  final String packageName;
}

void main() {
  runApp(const RandomDomApp());
}

enum _TodoListViewMode { list, chart }

class RandomDomApp extends StatefulWidget {
  const RandomDomApp({super.key});

  @override
  State<RandomDomApp> createState() => _RandomDomAppState();
}

class TaskBalanceUtils {
  const TaskBalanceUtils._();

  static const double _minItemWeight = 0.1;
  static const double _maxItemWeight = 9999.0;

  static double itemBalance(List<RandomDomItem> items) {
    final seriousWeight = items
        .where((item) => item.category == ItemCategory.serious)
        .fold<double>(0, (sum, item) => sum + item.weight);
    final funWeight = items
        .where((item) => item.category == ItemCategory.fun)
        .fold<double>(0, (sum, item) => sum + item.weight);
    final totalWeight = seriousWeight + funWeight;

    if (totalWeight <= 0) {
      return 0;
    }

    return ((funWeight / totalWeight) * 2.0) - 1.0;
  }

  static List<RandomDomItem> applyBalance(List<RandomDomItem> items, double balance) {
    final normalizedBalance = balance.clamp(-1.0, 1.0).toDouble();
    final seriousItems = items
        .where((item) => item.category == ItemCategory.serious)
        .toList(growable: false);
    final funItems = items
        .where((item) => item.category == ItemCategory.fun)
        .toList(growable: false);

    if (seriousItems.isEmpty || funItems.isEmpty) {
      return items;
    }

    final seriousWeight = seriousItems.fold<double>(0, (sum, item) => sum + item.weight);
    final funWeight = funItems.fold<double>(0, (sum, item) => sum + item.weight);
    final totalWeight = seriousWeight + funWeight;

    if (totalWeight <= 0) {
      return items;
    }

    final minReachableFunWeight = max(
      funItems.length * _minItemWeight,
      totalWeight - (seriousItems.length * _maxItemWeight),
    );
    final maxReachableFunWeight = min(
      funItems.length * _maxItemWeight,
      totalWeight - (seriousItems.length * _minItemWeight),
    );
    final targetFunWeight = (totalWeight * ((normalizedBalance + 1.0) / 2.0)).clamp(
      minReachableFunWeight,
      maxReachableFunWeight,
    ).toDouble();

    if ((targetFunWeight - funWeight).abs() < 1e-9) {
      return items;
    }

    final adjustedSeriousWeights = _adjustGroupWeights(
      seriousItems.map((item) => item.weight).toList(),
      totalWeight - targetFunWeight,
    );
    final adjustedFunWeights = _adjustGroupWeights(
      funItems.map((item) => item.weight).toList(),
      targetFunWeight,
    );

    final result = <RandomDomItem>[];
    var seriousIndex = 0;
    var funIndex = 0;
    for (final item in items) {
      if (item.category == ItemCategory.serious) {
        result.add(item.copyWith(weight: adjustedSeriousWeights[seriousIndex]));
        seriousIndex += 1;
        continue;
      }

      result.add(item.copyWith(weight: adjustedFunWeights[funIndex]));
      funIndex += 1;
    }

    return result;
  }

  static List<double> _adjustGroupWeights(List<double> weights, double targetTotalWeight) {
    final adjustedWeights = List<double>.from(weights);
    final minTotalWeight = adjustedWeights.length * _minItemWeight;
    final maxTotalWeight = adjustedWeights.length * _maxItemWeight;
    var remainingDelta = targetTotalWeight.clamp(minTotalWeight, maxTotalWeight).toDouble() -
        adjustedWeights.fold<double>(0, (sum, weight) => sum + weight);
    var activeIndexes = List<int>.generate(adjustedWeights.length, (index) => index);

    while (remainingDelta.abs() >= 1e-9 && activeIndexes.isNotEmpty) {
      final perItemDelta = remainingDelta / activeIndexes.length;
      var appliedDelta = 0.0;
      final nextActiveIndexes = <int>[];

      for (final index in activeIndexes) {
        final currentWeight = adjustedWeights[index];
        final nextWeight = (currentWeight + perItemDelta).clamp(
          _minItemWeight,
          _maxItemWeight,
        ).toDouble();
        adjustedWeights[index] = nextWeight;
        appliedDelta += nextWeight - currentWeight;
        if (nextWeight > _minItemWeight + 1e-9 && nextWeight < _maxItemWeight - 1e-9) {
          nextActiveIndexes.add(index);
        }
      }

      if (appliedDelta.abs() < 1e-9) {
        break;
      }

      remainingDelta -= appliedDelta;
      activeIndexes = nextActiveIndexes;
    }

    return adjustedWeights;
  }

  static String label(double balance) {
    final normalizedBalance = balance.clamp(-1.0, 1.0).toDouble();
    if (normalizedBalance > 0.1) {
      return 'Больше весёлых';
    }
    if (normalizedBalance < -0.1) {
      return 'Больше серьёзных';
    }
    return 'Сбалансировано';
  }
}

class _TaskDistributionChart extends CustomPainter {
  static const double _maxOuterRadius = 100.0;

  const _TaskDistributionChart({
    required this.items,
  });

  final List<RandomDomItem> items;

  @override
  void paint(Canvas canvas, Size size) {
    final totalWeight = items.fold<double>(0, (sum, item) => sum + item.weight);
    if (totalWeight <= 0) {
      return;
    }

    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = _outerRadiusForSize(size);
    final chartRect = Rect.fromCircle(center: center, radius: outerRadius);
    var startAngle = -pi / 2;

    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      final sweepAngle = (item.weight / totalWeight) * (2 * pi);
      final color = _colorForItem(item, index);

      final paint = Paint()
        ..style = PaintingStyle.fill
        ..color = color;

      canvas.drawArc(chartRect, startAngle, sweepAngle, true, paint);

      if (item.category == ItemCategory.serious) {
        final segmentPath = Path()
          ..moveTo(center.dx, center.dy)
          ..lineTo(
            center.dx + outerRadius * cos(startAngle),
            center.dy + outerRadius * sin(startAngle),
          )
          ..arcTo(chartRect, startAngle, sweepAngle, false)
          ..close();
        final hatchPaint = Paint()
          ..color = const Color.fromARGB(55, 0, 0, 0)
          ..strokeWidth = 2;

        canvas
          ..save()
          ..clipPath(segmentPath);
        for (var offset = -size.height;
            offset < size.width + size.height;
            offset += 12) {
          canvas.drawLine(
            Offset(offset, size.height),
            Offset(offset + size.height, 0),
            hatchPaint,
          );
        }
        canvas.restore();
      }

      startAngle += sweepAngle;
    }
  }

  @override
  bool shouldRepaint(covariant _TaskDistributionChart oldDelegate) {
    return oldDelegate.items != items;
  }

  static Color _colorForItem(RandomDomItem item, int index) {
    final hue = item.category == ItemCategory.fun
        ? 24.0 + (index * 14.0)
        : 210.0 + (index * 11.0);
    final color = HSLColor.fromAHSL(1.0, hue % 360.0, 0.75, 0.6);
    return color.toColor();
  }

  static double _outerRadiusForSize(Size size) {
    return min(_maxOuterRadius, size.shortestSide / 2);
  }

  static int? itemIndexAtPosition({
    required List<RandomDomItem> items,
    required Offset localPosition,
    required Size size,
  }) {
    final totalWeight = items.fold<double>(0, (sum, item) => sum + item.weight);
    if (totalWeight <= 0) {
      return null;
    }

    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = _outerRadiusForSize(size);
    final distanceFromCenter = (localPosition - center).distance;
    if (distanceFromCenter > outerRadius) {
      return null;
    }

    final pointAngle = atan2(localPosition.dy - center.dy, localPosition.dx - center.dx);
    var normalizedAngle = pointAngle + (pi / 2);
    if (normalizedAngle < 0) {
      normalizedAngle += 2 * pi;
    }

    var cumulativeAngle = 0.0;
    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      final sweepAngle = (item.weight / totalWeight) * (2 * pi);
      if (normalizedAngle < cumulativeAngle + sweepAngle) {
        return index;
      }
      cumulativeAngle += sweepAngle;
    }

    return items.isEmpty ? null : items.length - 1;
  }
}

class _RandomDomAppState extends State<RandomDomApp> {
  static const MethodChannel _androidAppsChannel = MethodChannel('randomdom/android_apps');
  static const ValueKey<String> _taskDistributionChartKey = ValueKey<String>(
    'task_distribution_chart',
  );
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  RandomDomConfig? _config;
  String? _configFilePath;
  List<String> _searchedConfigPaths = const [];
  String? _error;
  String? _status;
  String _selectedMood = 'neutral';
  bool _startupMoodAsked = false;
  bool _showDebugLog = false;
  final List<String> _runtimeLog = [];
  String _selectedListId = 'main';
  _TodoListViewMode _listViewMode = _TodoListViewMode.list;
  int? _editingIndex;
  ItemType _editingType = ItemType.text;
  ItemCategory _editingCategory = ItemCategory.serious;
  final TextEditingController _editingValueController = TextEditingController();
  final TextEditingController _editingWeightController = TextEditingController();
  SelectionResult? _lastResult;
  TodoStoreData _todoStore = const TodoStoreData();
  bool _todoDataLoaded = false;
  TodoItem? _lastTodo;
  bool _isSelecting = false;
  Future<void> _chartWeightUpdateFuture = Future<void>.value();
  Future<void> _balanceUpdateFuture = Future<void>.value();
  Future<void> _todoWriteFuture = Future<void>.value();
  final Set<int> _activeChartTapPointers = <int>{};
  String? _rollingPreview;
  final Random _random = Random();
  final RandomDomExecutor _executor = RandomDomExecutor();

  @override
  void initState() {
    super.initState();
    _loadDefaultConfig();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showStartupMoodDialog();
    });
  }

  @override
  void dispose() {
    _activeChartTapPointers.clear();
    _editingValueController.dispose();
    _editingWeightController.dispose();
    super.dispose();
  }

  Future<void> _showStartupMoodDialog() async {
    if (!mounted || _startupMoodAsked) {
      return;
    }

    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || Localizations.maybeLocaleOf(dialogContext) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showStartupMoodDialog();
      });
      return;
    }

    try {
      final selectedMood = await showDialog<String>(
        context: dialogContext,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Как настроение?'),
          content: Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop('bad'),
                  child: const Text('Плохо'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop('neutral'),
                  child: const Text('Хорошо'),
                ),
              ),
            ],
          ),
        ),
      );

      if (!mounted) {
        return;
      }

      if (selectedMood == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showStartupMoodDialog();
        });
        return;
      }

      setState(() {
        _selectedMood = selectedMood;
        _status = selectedMood == 'bad' ? 'Настроение: плохо' : 'Настроение: хорошо';
        _startupMoodAsked = true;
      });
      _addLog('Startup mood selected: $_selectedMood');
      if (_todoDataLoaded) {
        unawaited(_recordMood());
      }
    } catch (exception) {
      _addLog('Startup mood dialog failed: $exception');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showStartupMoodDialog();
      });
    }
  }

  void _addLog(String message) {
    final time = DateTime.now().toIso8601String().substring(11, 19);
    final line = '[$time] $message';
    _runtimeLog.add(line);
    if (_runtimeLog.length > 80) {
      _runtimeLog.removeRange(0, _runtimeLog.length - 80);
    }
    debugPrint('[RandomDom] $line');
    if (mounted) {
      setState(() {});
    }
  }

  Future<List<String>> _candidateConfigPaths() async {
    final paths = <String>{
      'config.json',
      '../config.json',
    };

    final separator = Platform.pathSeparator;
    final executablePath = Platform.resolvedExecutable;
    final separatorIndex = executablePath.lastIndexOf(separator);
    if (separatorIndex > 0) {
      final executableDir = executablePath.substring(0, separatorIndex);
      paths.add('$executableDir${Platform.pathSeparator}config.json');
    }

    try {
      final appDir = await getApplicationDocumentsDirectory();
      paths.add('${appDir.path}${Platform.pathSeparator}config.json');
    } catch (_) {
    }

    return paths.toList();
  }

  Future<File?> _findExistingConfigFile() async {
    final candidates = await _candidateConfigPaths();
    setState(() {
      _searchedConfigPaths = candidates;
    });

    for (final path in candidates) {
      final file = File(path);
      if (file.existsSync()) {
        return file;
      }
    }

    return null;
  }

  Future<void> _openConfigFile(File file) async {
    final jsonMap = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final config = RandomDomConfig.fromJson(jsonMap);

    _todoDataLoaded = false;
    setState(() {
      _error = null;
      _config = config;
      _configFilePath = file.path;
      _selectedListId = config.lists.containsKey('main')
          ? 'main'
          : config.lists.keys.first;
      _status = 'Конфиг загружен: ${file.path}';
    });
    _addLog('Config loaded from ${file.path}');
    await _loadTodos(file.path);
  }

  File _todosFile(String configPath) {
    final separator = Platform.pathSeparator;
    final index = configPath.lastIndexOf(separator);
    final dir = index < 0 ? '' : configPath.substring(0, index + 1);
    return File('${dir}todos.json');
  }

  Future<void> _loadTodos(String configPath) async {
    try {
      final file = _todosFile(configPath);
      if (!await file.exists()) {
        _todoStore = const TodoStoreData();
        return;
      }
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (!mounted) {
        return;
      }
      setState(() {
        _todoStore = TodoStoreData.fromJson(json);
      });
      _addLog('Todos loaded: ${_todoStore.todos.length}');
    } catch (exception) {
      _addLog('Todos load error: $exception');
    } finally {
      if (mounted) {
        setState(() => _todoDataLoaded = true);
        if (_startupMoodAsked) unawaited(_recordMood());
      }
    }
  }

  Future<void> _recordMood() async {
    if (!_todoStore.moodAdjustmentEnabled) return;
    final now = DateTime.now().toUtc();
    final cutoff = now.subtract(const Duration(days: 7));
    _todoStore = _todoStore.copyWith(moodLog: [
      ..._todoStore.moodLog.where((entry) => !entry.at.isBefore(cutoff)),
      MoodEntry(mood: _selectedMood, at: now),
    ]);
    try {
      await _persistTodos(_todoStore.todos);
    } catch (_) {}
  }

  Future<void> _configureMoodAdjustment() async {
    var enabled = _todoStore.moodAdjustmentEnabled;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Настройки настроения'),
          content: SwitchListTile(
            title: const Text('Учитывать историю настроения'),
            value: enabled,
            onChanged: (value) => update(() => enabled = value),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
            ElevatedButton(onPressed: () => Navigator.pop(context, enabled), child: const Text('Сохранить')),
          ],
        ),
      ),
    );
    if (result == null || !mounted || result == _todoStore.moodAdjustmentEnabled) return;
    _todoStore = _todoStore.copyWith(moodAdjustmentEnabled: result);
    if (result) {
      await _recordMood();
    } else {
      try {
        await _persistTodos(_todoStore.todos);
      } catch (_) {}
    }
  }

  Future<void> _persistTodos(List<TodoItem> todos) async {
    final configPath = _configFilePath;
    setState(() {
      _todoStore = _todoStore.copyWith(todos: todos);
    });
    if (configPath == null) {
      return;
    }
    final snapshot = '${const JsonEncoder.withIndent('  ').convert(_todoStore.toJson())}\n';
    final write = _todoWriteFuture.then((_) async {
      try {
        final file = _todosFile(configPath);
        final tempFile = File('${file.path}.tmp');
        await tempFile.writeAsString(snapshot);
        await tempFile.rename(file.path);
      } catch (exception) {
        _addLog('Todos persist error: $exception');
        if (mounted) {
          setState(() {
            _error = 'Ошибка сохранения задач: $exception';
          });
        }
        rethrow;
      }
    });
    _todoWriteFuture = write.catchError((Object _) {});
    await write;
  }

  Future<void> _configureTodoSync(String url, String token, bool wifiOnly) async {
    final previous = _todoStore;
    _todoStore = _todoStore.copyWith(syncUrl: url.trim(), syncToken: token, syncWifiOnly: wifiOnly);
    try {
      await _persistTodos(_todoStore.todos);
    } catch (_) {
      _todoStore = _todoStore.copyWith(
        syncUrl: previous.syncUrl, syncToken: previous.syncToken, syncWifiOnly: previous.syncWifiOnly,
      );
      rethrow;
    }
  }

  Future<List<TodoItem>> _syncTodoStore() async {
    await _todoWriteFuture;
    final todos = await syncTodos(_todoStore);
    if (_todoStore.syncUrl.trim().isNotEmpty) {
      _todoStore = _todoStore.copyWith(lastSync: DateTime.now().toUtc().toIso8601String());
      await _persistTodos(todos);
    }
    return todos;
  }

  Future<void> _openTodoScreen({String? category}) async {
    final config = _config;
    final navigator = _navigatorKey.currentState;
    if (config == null || navigator == null) {
      return;
    }
    final categories = [
      for (final list in config.lists.values)
        for (final item in list.items)
          if (item.type != ItemType.nestedList) item.value,
    ];
    await navigator.push(MaterialPageRoute<void>(
      builder: (_) => TodoScreen(
        initialTodos: _todoStore.todos,
        categories: categories,
        initialCategory: category,
        onChanged: _persistTodos,
        syncUrl: _todoStore.syncUrl,
        syncToken: _todoStore.syncToken,
        syncWifiOnly: _todoStore.syncWifiOnly,
        onConfigureSync: _configureTodoSync,
        onSync: _syncTodoStore,
      ),
    ));
    if (mounted) {
      setState(() {
        _lastTodo = _lastTodo == null
            ? null
            : _todoStore.todos
                .where((t) => t.id == _lastTodo!.id && !t.deleted && !t.completed)
                .firstOrNull;
      });
    }
  }

  Future<void> _completeLastTodo() async {
    final todo = _lastTodo;
    if (todo == null) {
      return;
    }
    final result = completeTodo(_todoStore.todos, todo.id, DateTime.now(), newTodoId);
    await _persistTodos(result.todos);
    setState(() {
      _lastTodo = null;
      _status = result.next == null ? 'Задача выполнена' : 'Задача выполнена, создана следующая';
    });
  }

  Future<void> _openTodoAttachment() async {
    final attachment = _lastTodo?.attachment;
    if (attachment == null || attachment.isEmpty) {
      return;
    }
    final isLink = attachment.contains('://');
    await _executeSelection(SelectionResult(
      sourceListId: _selectedListId,
      item: RandomDomItem(
        id: 'attachment',
        type: isLink ? ItemType.link : ItemType.file,
        value: attachment,
        weight: 1,
        category: ItemCategory.serious,
      ),
    ));
  }

  Future<void> _loadDefaultConfig() async {
    final file = await _findExistingConfigFile();
    if (file == null) {
      setState(() {
        _error = 'Не найден config.json. Можно создать новый автоматически.';
        _config = null;
        _configFilePath = null;
      });
      return;
    }

    try {
      await _openConfigFile(file);
    } catch (exception) {
      setState(() {
        _error = 'Ошибка загрузки конфига: $exception';
      });
    }
  }

  RandomDomConfig _buildDefaultConfig() {
    return RandomDomConfig(
      schemaVersion: 2,
      moodPolicy: MoodPolicy.defaultPolicy(),
      lists: {
        'main': RandomDomList(
          name: 'Основные дела',
          items: const [
            RandomDomItem(
              id: 'item_1',
              type: ItemType.text,
              value: 'Добавь свои дела в редакторе',
              weight: 1.0,
              category: ItemCategory.serious,
            ),
          ],
        ),
      },
    );
  }

  Future<String> _defaultConfigTargetPath() async {
    if (Platform.isAndroid || Platform.isIOS) {
      final appDir = await getApplicationDocumentsDirectory();
      return '${appDir.path}${Platform.pathSeparator}config.json';
    }
    return 'config.json';
  }

  Future<void> _createDefaultConfig() async {
    try {
      final targetPath = await _defaultConfigTargetPath();
      final config = _buildDefaultConfig();
      final file = File(targetPath);
      await file.parent.create(recursive: true);
      const encoder = JsonEncoder.withIndent('  ');
      await file.writeAsString('${encoder.convert(config.toJson())}\n');
      await _openConfigFile(file);
      setState(() {
        _status = 'Создан новый конфиг: $targetPath';
      });
    } catch (exception) {
      setState(() {
        _error = 'Не удалось создать config.json: $exception';
      });
    }
  }

  Future<void> _persistConfig(RandomDomConfig config) async {
    final configPath = _configFilePath;
    if (configPath == null || configPath.isEmpty) {
      setState(() {
        _error = 'Путь к config.json не определён. Перезагрузите конфиг.';
      });
      _addLog('Persist failed: config path is null or empty');
      return;
    }

    try {
      _addLog('Persisting config to $configPath');
      final file = File(configPath);
      final tempFile = File('$configPath.tmp');
      final encoder = const JsonEncoder.withIndent('  ');
      final jsonText = encoder.convert(config.toJson());

      await file.parent.create(recursive: true);
      _addLog('Writing temp file ${tempFile.path}');
      await tempFile.writeAsString('$jsonText\n');
      
      if (await file.exists()) {
        _addLog('Deleting old config file');
        await file.delete();
      }
      
      _addLog('Renaming temp file to $configPath');
      await tempFile.rename(configPath);
      _addLog('Config persisted successfully');

      setState(() {
        _status = 'Сохранено в $configPath';
        _error = null;
      });
    } catch (exception) {
      _addLog('Persist error: $exception');
      setState(() {
        _error = 'Ошибка сохранения: $exception';
      });
      rethrow;
    }
  }

  Future<void> _selectRandom() async {
    final config = _config;
    if (config == null || _isSelecting) {
      return;
    }

    try {
      setState(() {
        _isSelecting = true;
        _error = null;
      });

      final activeList = config.lists[_selectedListId];
      if (activeList != null && activeList.items.isNotEmpty) {
        await _runRollAnimation(activeList);
      }

      final result = await RandomDomEngine(
        config: config,
        moodAdjustment: _todoStore.moodAdjustmentEnabled
        ? moodAdjustment(_todoStore.moodLog, DateTime.now())
        : 0,
      ).selectFromList(
        listId: _selectedListId,
        mood: _selectedMood,
      );
      _addLog('Random selected: ${result.item.value} (${result.item.type.name})');

      final todo = topTodoForCategory(
        _todoStore.todos,
        categoryKeyOf(result.item.value),
        DateTime.now(),
      );
      setState(() {
        _lastResult = result;
        _lastTodo = todo;
        _status = 'Готово';
      });
      // With a todo in the category the user decides when to open the link/app.
      if (todo == null) {
        await _executeSelection(result);
      }
    } catch (exception) {
      setState(() {
        _error = 'Ошибка выбора: $exception';
      });
    } finally {
      setState(() {
        _isSelecting = false;
        _rollingPreview = null;
      });
    }
  }

  Future<void> _runRollAnimation(RandomDomList list) async {
    const frames = 12;
    for (var index = 0; index < frames; index++) {
      if (!mounted) {
        return;
      }
      final preview = list.items[_random.nextInt(list.items.length)].value;
      setState(() {
        _rollingPreview = preview;
      });
      await Future<void>.delayed(const Duration(milliseconds: 70));
    }
  }

  String _typeLabel(ItemType type) {
    return switch (type) {
      ItemType.text => 'Текст',
      ItemType.link => 'Ссылка',
      ItemType.file => 'Файл',
      ItemType.folder => 'Папка',
      if(!Platform.isWindows) {
        ItemType.application => 'Приложение',
      }
      ItemType.nestedList => 'Вложенный список',
      ItemType.randomFileFromFolder => 'Случайный файл из папки',
    };
  }

  String _categoryLabel(ItemCategory category) {
    return category == ItemCategory.fun ? 'Весёлое' : 'Серьёзное';
  }

  bool _requiresPathValue(ItemType type) {
    return type == ItemType.file ||
        type == ItemType.folder ||
        type == ItemType.randomFileFromFolder;
  }

  bool _isLikelyPath(String value) {
    return value.contains(':/') ||
        value.contains(':\\') ||
        value.startsWith('/') ||
        value.startsWith('~/');
  }

  String? _validateValueForType({
    required ItemType type,
    required String value,
  }) {
    if (value.isEmpty) {
      return 'Значение обязательно';
    }

    if (type == ItemType.link) {
      final uri = Uri.tryParse(value);
      if (uri == null || !uri.hasScheme) {
        return 'Для типа "Ссылка" нужен корректный URL';
      }
    }

    if (_requiresPathValue(type) && !_isLikelyPath(value)) {
      return 'Для этого типа ожидается путь к файлу/папке';
    }

    if (type == ItemType.nestedList && !(_config?.lists.containsKey(value) ?? false)) {
      return 'Вложенный список "$value" не найден';
    }

    if (type == ItemType.application) {
      final packagePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$');
      if (!packagePattern.hasMatch(value)) {
        return 'Для типа "Приложение" нужен package name, например com.android.settings';
      }
    }

    return null;
  }

  Future<void> _executeSelection(SelectionResult result) async {
    try {
      final message = await _executor.execute(result);
      _addLog('Execute success: ${result.item.type.name} -> ${result.item.value}');
      setState(() {
        _status = message;
        _error = null;
      });
    } catch (exception) {
      _addLog('Execute error: $exception');
      setState(() {
        _error = 'Ошибка запуска: $exception';
      });
    }
  }

  Future<void> _executeLastResult() async {
    final result = _lastResult;
    if (result == null) {
      return;
    }
    await _executeSelection(result);
  }

  Future<void> _adjustWeight(double delta) async {
    final config = _config;
    final result = _lastResult;
    if (config == null || result == null) {
      return;
    }

    final list = config.lists[result.sourceListId];
    if (list == null) {
      return;
    }

    final index = list.items.indexWhere((item) => item.id == result.item.id);
    if (index < 0) {
      return;
    }

    final oldItem = list.items[index];
    final updatedWeight = (oldItem.weight + delta).clamp(0.1, 9999.0);
    final updatedItem = oldItem.copyWith(weight: updatedWeight);
    final updatedItems = [...list.items];
    updatedItems[index] = updatedItem;

    final updatedList = list.copyWith(items: updatedItems);
    final updatedLists = {...config.lists, result.sourceListId: updatedList};
    final updatedConfig = config.copyWith(
      schemaVersion: 2,
      lists: updatedLists,
    );

    setState(() {
      _config = updatedConfig;
      _lastResult = result.copyWith(item: updatedItem);
    });

    await _persistConfig(updatedConfig);
  }

  Future<void> _applyCategoryBalance(double balance) async {
    final config = _config;
    if (config == null) {
      return;
    }

    final list = config.lists[_selectedListId];
    if (list == null) {
      return;
    }

    final updatedItems = TaskBalanceUtils.applyBalance(list.items, balance);
    if (updatedItems == list.items) {
      return;
    }

    final updatedList = list.copyWith(items: updatedItems);
    final updatedConfig = config.copyWith(
      schemaVersion: 2,
      lists: {...config.lists, _selectedListId: updatedList},
    );

    setState(() {
      _config = updatedConfig;
      _status = 'Баланс задач: ${TaskBalanceUtils.label(balance)}';
    });
    await _persistConfig(updatedConfig);
  }

  void _queueCategoryBalanceUpdate(double balance) {
    final updateFuture = _balanceUpdateFuture
        .catchError((Object _) {})
        .then<void>((_) => _applyCategoryBalance(balance));
    _balanceUpdateFuture = updateFuture;
    unawaited(updateFuture);
  }

  Future<void> _saveAndApplyConfig(RandomDomConfig config) async {
    setState(() {
      _config = config;
    });
    await _persistConfig(config);
  }

  Future<void> _addList() async {
    final config = _config;
    if (config == null) {
      return;
    }

    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) {
      _addLog('Add list dialog skipped: navigator context is null');
      return;
    }

    final listNameController = TextEditingController();
    final listIdController = TextEditingController();

    final created = await showDialog<bool>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        title: const Text('Новый список'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: listIdController,
              decoration: const InputDecoration(labelText: 'ID списка'),
            ),
            TextField(
              controller: listNameController,
              decoration: const InputDecoration(labelText: 'Название'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Создать'),
          ),
        ],
      ),
    );

    if (created != true) {
      return;
    }

    final newId = listIdController.text.trim();
    final newName = listNameController.text.trim();
    if (newId.isEmpty || newName.isEmpty) {
      setState(() {
        _error = 'ID и название списка обязательны';
      });
      return;
    }
    if (config.lists.containsKey(newId)) {
      setState(() {
        _error = 'Список с ID "$newId" уже существует';
      });
      return;
    }

    final updatedLists = {
      ...config.lists,
      newId: RandomDomList(name: newName, items: const []),
    };
    final updatedConfig = config.copyWith(schemaVersion: 2, lists: updatedLists);

    setState(() {
      _selectedListId = newId;
    });
    await _saveAndApplyConfig(updatedConfig);
  }

  Future<void> _renameCurrentList() async {
    final config = _config;
    if (config == null) {
      return;
    }

    final list = config.lists[_selectedListId];
    if (list == null) {
      return;
    }

    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) {
      _addLog('Rename list dialog skipped: navigator context is null');
      return;
    }

    final nameController = TextEditingController(text: list.name);
    final ok = await showDialog<bool>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        title: const Text('Переименовать список'),
        content: TextField(
          controller: nameController,
          decoration: const InputDecoration(labelText: 'Название списка'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (ok != true) {
      return;
    }

    final name = nameController.text.trim();
    if (name.isEmpty) {
      return;
    }

    final updatedList = list.copyWith(name: name);
    final updatedConfig = config.copyWith(
      schemaVersion: 2,
      lists: {...config.lists, _selectedListId: updatedList},
    );
    await _saveAndApplyConfig(updatedConfig);
  }

  Future<void> _deleteCurrentList() async {
    final config = _config;
    if (config == null || config.lists.length <= 1) {
      setState(() {
        _error = 'Нужно оставить хотя бы один список';
      });
      return;
    }

    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) {
      _addLog('Delete list dialog skipped: navigator context is null');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        title: const Text('Удалить список?'),
        content: Text('Список "$_selectedListId" будет удалён'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      return;
    }

    final updatedLists = {...config.lists}..remove(_selectedListId);
    final nextListId = updatedLists.keys.first;
    final updatedConfig = config.copyWith(schemaVersion: 2, lists: updatedLists);

    setState(() {
      _selectedListId = nextListId;
      _lastResult = null;
      _lastTodo = null;
    });
    await _saveAndApplyConfig(updatedConfig);
  }

  Future<String?> _pickApplication() async {
    if (!Platform.isAndroid) {
      return null;
    }

    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null) {
      return null;
    }

    showDialog<void>(
      context: dialogContext,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );

    final apps = <_InstalledAndroidApp>[];
    try {
      final rawApps = await _androidAppsChannel.invokeMethod<List<dynamic>>('getInstalledApps');
      for (final entry in rawApps ?? const <dynamic>[]) {
        if (entry is! Map) {
          continue;
        }
        final appName = '${entry['appName'] ?? ''}'.trim();
        final packageName = '${entry['packageName'] ?? ''}'.trim();
        if (appName.isEmpty || packageName.isEmpty) {
          continue;
        }
        apps.add(_InstalledAndroidApp(appName: appName, packageName: packageName));
      }
      apps.sort((a, b) => a.appName.toLowerCase().compareTo(b.appName.toLowerCase()));
    } catch (exception) {
      _addLog('Failed to load apps list: $exception');
    } finally {
      if (dialogContext.mounted) {
        Navigator.of(dialogContext).pop();
      }
    }

    if (apps.isEmpty) {
      if (!dialogContext.mounted) {
        return null;
      }
      await showDialog<void>(
        context: dialogContext,
        builder: (context) => AlertDialog(
          title: const Text('Список приложений пуст'),
          content: const Text('Не удалось получить установленные приложения.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return null;
    }

    if (!dialogContext.mounted) {
      return null;
    }

    String query = '';
    final selectedPackage = await showDialog<String>(
      context: dialogContext,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          final filtered = apps
              .where(
                (app) => app.appName.toLowerCase().contains(query.toLowerCase()) ||
                    app.packageName.toLowerCase().contains(query.toLowerCase()),
              )
              .toList();

          return AlertDialog(
            title: const Text('Выберите приложение'),
            content: SizedBox(
              width: double.maxFinite,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Поиск',
                      hintText: 'Название или package',
                    ),
                    onChanged: (value) {
                      setModalState(() {
                        query = value.trim();
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('Ничего не найдено'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (context, index) {
                              final app = filtered[index];
                              return ListTile(
                                leading: const Icon(Icons.apps),
                                title: Text(app.appName),
                                subtitle: Text(app.packageName),
                                onTap: () => Navigator.of(context).pop(app.packageName),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Отмена'),
              ),
            ],
          );
        },
      ),
    );

    return selectedPackage;
  }

  Future<void> _upsertItem({RandomDomItem? item, required int? index}) async {
    final config = _config;
    final list = config?.lists[_selectedListId];
    if (config == null || list == null) {
      return;
    }

    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null) {
      setState(() {
        _error = 'Не удалось открыть окно редактирования. Повторите попытку.';
      });
      _addLog('Upsert dialog skipped: navigator context is null');
      return;
    }

    ItemType selectedType = item?.type ?? ItemType.text;
    ItemCategory selectedCategory = item?.category ?? ItemCategory.serious;
    final isEditing = item != null && index != null;

    final valueController = TextEditingController(text: item?.value ?? '');
    final weightController = TextEditingController(
      text: (item?.weight ?? 1.0).toString(),
    );

    _addLog('Open fallback edit dialog: ${item?.id ?? 'new'}');
    final ok = await showDialog<bool>(
      context: dialogContext,
      builder: (modalContext) => StatefulBuilder(
        builder: (context, setModalState) {
          return AlertDialog(
            title: Text(isEditing ? 'Редактировать элемент' : 'Добавить элемент'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isEditing)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'ID: ${item.id}',
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                    ),
                  DropdownButtonFormField<ItemType>(
                    initialValue: selectedType,
                    decoration: const InputDecoration(labelText: 'Тип'),
                    items: ItemType.values
                        .map(
                          (type) => DropdownMenuItem<ItemType>(
                            value: type,
                            child: Text(_typeLabel(type)),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setModalState(() {
                          selectedType = value;
                        });
                      }
                    },
                  ),
                  if (selectedType == ItemType.application && Platform.isAndroid)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: valueController,
                            readOnly: true,
                            decoration: const InputDecoration(
                              labelText: 'Выбранное приложение (package)',
                            ),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: () async {
                              final packageName = await _pickApplication();
                              if (packageName != null && packageName.isNotEmpty) {
                                setModalState(() {
                                  valueController.text = packageName;
                                });
                              }
                            },
                            icon: const Icon(Icons.search),
                            label: const Text('Выбрать из установленных'),
                          ),
                        ],
                      ),
                    )
                  else
                    TextField(
                      controller: valueController,
                      decoration: const InputDecoration(labelText: 'Значение'),
                    ),
                  TextField(
                    controller: weightController,
                    decoration: const InputDecoration(labelText: 'Вес'),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                  DropdownButtonFormField<ItemCategory>(
                    initialValue: selectedCategory,
                    decoration: const InputDecoration(labelText: 'Категория'),
                    items: ItemCategory.values
                        .map(
                          (category) => DropdownMenuItem<ItemCategory>(
                            value: category,
                            child: Text(_categoryLabel(category)),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setModalState(() {
                          selectedCategory = value;
                        });
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(modalContext).pop(false),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(modalContext).pop(true),
                child: Text(isEditing ? 'Сохранить изменения' : 'Сохранить'),
              ),
            ],
          );
        },
      ),
    );

    if (ok != true) {
      _addLog('Fallback edit dialog canceled');
      return;
    }

    final value = valueController.text.trim();
    final weight = double.tryParse(weightController.text.trim());
    final validationError = _validateValueForType(type: selectedType, value: value);
    if (validationError != null || weight == null || weight <= 0) {
      setState(() {
        _error = validationError ?? 'Вес должен быть > 0';
      });
      return;
    }

    if (_requiresPathValue(selectedType) &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      final exists = selectedType == ItemType.folder || selectedType == ItemType.randomFileFromFolder
          ? Directory(value).existsSync()
          : File(value).existsSync();
      if (!exists) {
        if (!mounted) {
          return;
        }
        final pathDialogContext = _navigatorKey.currentContext;
        if (pathDialogContext == null) {
          return;
        }
        if (!pathDialogContext.mounted) {
          return;
        }
        final proceed = await showDialog<bool>(
          context: pathDialogContext,
          builder: (context) => AlertDialog(
            title: const Text('Путь не найден'),
            content: Text('Путь "$value" не существует. Сохранить всё равно?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Сохранить'),
              ),
            ],
          ),
        );
        if (proceed != true) {
          return;
        }
      }
    }

    final updatedItems = [...list.items];
    final updatedItem = RandomDomItem(
      id: item?.id ?? 'item_${DateTime.now().microsecondsSinceEpoch}',
      type: selectedType,
      value: value,
      weight: weight,
      category: selectedCategory,
    );

    if (index == null) {
      updatedItems.add(updatedItem);
    } else {
      updatedItems[index] = updatedItem;
    }

    final updatedList = list.copyWith(items: updatedItems);
    final updatedConfig = config.copyWith(
      schemaVersion: 2,
      lists: {...config.lists, _selectedListId: updatedList},
    );

    await _saveAndApplyConfig(updatedConfig);

    setState(() {
      _status = isEditing ? 'Элемент обновлён' : 'Элемент добавлен';
      _error = null;
    });
    _addLog(isEditing ? 'Fallback edit saved' : 'Item created from dialog');
  }

  Future<void> _editItem(int index) async {
    final config = _config;
    final list = config?.lists[_selectedListId];
    if (config == null || list == null || index < 0 || index >= list.items.length) {
      _addLog('Edit tap ignored: invalid index/list state');
      return;
    }

    final item = list.items[index];
    _addLog('Edit tap: index=$index id=${item.id} value="${item.value}"');
    setState(() {
      _editingIndex = index;
      _editingType = item.type;
      _editingCategory = item.category;
      _editingValueController.text = item.value;
      _editingWeightController.text = item.weight.toString();
      _status = 'Редактирование элемента';
      _error = null;
    });
  }

  void _cancelInlineEdit() {
    setState(() {
      _editingIndex = null;
      _status = 'Редактирование отменено';
    });
  }

  Future<void> _saveInlineEdit() async {
    final config = _config;
    final list = config?.lists[_selectedListId];
    final index = _editingIndex;
    if (config == null || list == null || index == null || index < 0 || index >= list.items.length) {
      return;
    }

    final value = _editingValueController.text.trim();
    final weight = double.tryParse(_editingWeightController.text.trim());
    final validationError = _validateValueForType(type: _editingType, value: value);
    if (validationError != null || weight == null || weight <= 0) {
      setState(() {
        _error = validationError ?? 'Вес должен быть > 0';
      });
      return;
    }

    final updatedItems = [...list.items];
    updatedItems[index] = updatedItems[index].copyWith(
      type: _editingType,
      value: value,
      weight: weight,
      category: _editingCategory,
    );

    final updatedList = list.copyWith(items: updatedItems);
    final updatedConfig = config.copyWith(
      schemaVersion: 2,
      lists: {...config.lists, _selectedListId: updatedList},
    );

    await _saveAndApplyConfig(updatedConfig);
    setState(() {
      _editingIndex = null;
      _status = 'Элемент обновлён';
      _error = null;
    });
    _addLog('Inline edit saved index=$index');
  }

  Future<void> _deleteInlineEdit() async {
    final config = _config;
    final list = config?.lists[_selectedListId];
    final index = _editingIndex;
    if (config == null || list == null || index == null || index < 0 || index >= list.items.length) {
      _addLog('Inline delete ignored: invalid state');
      return;
    }

    try {
      _addLog('Starting inline delete for index=$index');
      final updatedItems = [...list.items]..removeAt(index);
      final updatedList = list.copyWith(items: updatedItems);
      final updatedConfig = config.copyWith(
        schemaVersion: 2,
        lists: {...config.lists, _selectedListId: updatedList},
      );

      await _saveAndApplyConfig(updatedConfig);
      setState(() {
        _editingIndex = null;
        _status = 'Элемент удалён';
        _error = null;
      });
      _addLog('Inline edit deleted index=$index');
    } catch (exception) {
      _addLog('Inline delete error: $exception');
      setState(() {
        _error = 'Ошибка удаления: $exception';
      });
    }
  }

  Future<void> _deleteItem(String itemId) async {
    _addLog('Delete button clicked for id=$itemId');
    
    final config = _config;
    final list = config?.lists[_selectedListId];
    if (config == null || list == null) {
      _addLog('Delete ignored: list not available');
      return;
    }

    final index = list.items.indexWhere((item) => item.id == itemId);
    if (index < 0) {
      setState(() {
        _error = 'Элемент уже отсутствует в списке';
      });
      _addLog('Delete ignored: id=$itemId not found');
      return;
    }

    if (index < 0 || index >= list.items.length) {
      _addLog('Delete ignored: invalid index=$index, list has ${list.items.length} items');
      return;
    }

    // Сохраняем значение и контекст до показа диалога
    final itemValue = list.items[index].value;
    final dialogContext = _navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) {
      _addLog('Delete ignored: navigator context is null');
      return;
    }

    _addLog('Showing delete confirmation dialog for item: $itemValue');
    
    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: dialogContext,
        builder: (context) => AlertDialog(
          title: const Text('Удалить элемент?'),
          content: Text('"$itemValue" будет удалён'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Удалить'),
            ),
          ],
        ),
      );
      _addLog('Dialog result: confirmed=$confirmed');
    } catch (exception, stackTrace) {
      _addLog('Dialog error: $exception');
      _addLog('Stack trace: $stackTrace');
      setState(() {
        _error = 'Ошибка показа диалога: $exception';
      });
      return;
    }

    if (confirmed != true) {
      _addLog('Delete canceled for index=$index');
      return;
    }

    try {
      _addLog('Starting delete for index=$index');
      final updatedItems = [...list.items]..removeAt(index);
      final updatedList = list.copyWith(items: updatedItems);
      final updatedConfig = config.copyWith(
        schemaVersion: 2,
        lists: {...config.lists, _selectedListId: updatedList},
      );

      await _saveAndApplyConfig(updatedConfig);
      _addLog('Deleted item index=$index');
      setState(() {
        _status = 'Элемент удалён успешно';
      });
    } catch (exception) {
      _addLog('Delete error: $exception');
      setState(() {
        _error = 'Ошибка удаления: $exception';
      });
    }
  }

  String _openButtonLabel(ItemType type) {
    return switch (type) {
      ItemType.link => 'Открыть ссылку',
      ItemType.application => 'Запустить приложение',
      _ => 'Открыть',
    };
  }

  String _describeResult() {
    final result = _lastResult;
    if (result == null) {
      return '';
    }
    if (result.resolvedFilePath != null) {
      return '${result.item.value} -> ${result.resolvedFilePath}';
    }
    return result.item.value;
  }

  List<RandomDomItem> _currentItems() {
    final currentList = _config?.lists[_selectedListId];
    return currentList?.items ?? const <RandomDomItem>[];
  }

  List<RandomDomItem> _chartSortedItems(List<RandomDomItem> items) {
    final sortedItems = List<RandomDomItem>.from(items)
      ..sort((a, b) {
        if (a.category == ItemCategory.serious && b.category == ItemCategory.fun) {
          return -1;
        } else if (a.category == ItemCategory.fun && b.category == ItemCategory.serious) {
          return 1;
        }
        return 0;
      });
    return sortedItems;
  }

  String _chartItemsSignature(List<RandomDomItem> sortedItems) {
    return sortedItems
        .map((item) => '${item.id}:${item.category.name}:${item.weight.toStringAsFixed(6)}')
        .join('|');
  }

  Future<void> _updateListItemWeightFromChart({
    required String listId,
    required String itemId,
    required String expectedChartSignature,
    required _TodoListViewMode expectedViewMode,
    required double delta,
  }) async {
    final config = _config;
    if (config == null) {
      return;
    }
    final list = config.lists[listId];
    if (list == null) {
      return;
    }
    if (_listViewMode != expectedViewMode) {
      return;
    }
    if (_selectedListId != listId) {
      return;
    }
    final currentSortedItems = _chartSortedItems(list.items);
    if (_chartItemsSignature(currentSortedItems) != expectedChartSignature) {
      return;
    }
    final itemIndex = list.items.indexWhere((item) => item.id == itemId);
    if (itemIndex < 0) {
      return;
    }

    final updatedItems = [...list.items];
    final oldWeight = updatedItems[itemIndex].weight;
    final updatedWeight = (oldWeight + delta).clamp(0.1, 9999.0);
    if (updatedWeight == oldWeight) {
      return;
    }
    final updatedItem = updatedItems[itemIndex].copyWith(weight: updatedWeight);
    updatedItems[itemIndex] = updatedItem;

    final updatedConfig = config.copyWith(
      schemaVersion: 2,
      lists: {...config.lists, listId: list.copyWith(items: updatedItems)},
    );

    try {
      await _persistConfig(updatedConfig);
      if (!mounted) {
        return;
      }
      final latestConfig = _config;
      var nextConfig = updatedConfig;
      RandomDomItem? nextItem = updatedItem;
      if (latestConfig != null) {
        final latestList = latestConfig.lists[listId];
        final latestItemIndex =
            latestList?.items.indexWhere((item) => item.id == itemId) ?? -1;
        if (latestList == null || latestItemIndex < 0) {
          nextConfig = latestConfig;
          nextItem = null;
        } else {
          final latestItem = latestList.items[latestItemIndex];
          if ((latestItem.weight - oldWeight).abs() > 1e-9) {
            nextConfig = latestConfig;
            nextItem = latestItem;
          } else {
            final rebasedItems = [...latestList.items];
            nextItem = latestItem.copyWith(weight: updatedWeight);
            rebasedItems[latestItemIndex] = nextItem;
            nextConfig = latestConfig.copyWith(
              schemaVersion: 2,
              lists: {
                ...latestConfig.lists,
                listId: latestList.copyWith(items: rebasedItems),
              },
            );
          }
        }
      }
      final appliedConfig = nextConfig;
      final appliedItem = nextItem;
      setState(() {
        _config = appliedConfig;
        if (appliedItem != null &&
            _lastResult?.sourceListId == listId &&
            _lastResult?.item.id == appliedItem.id) {
          _lastResult = _lastResult!.copyWith(item: appliedItem);
        }
      });
    } catch (error, stackTrace) {
      _addLog('Chart weight persist error: $error');
      _addLog('Stack trace: $stackTrace');
      if (!mounted) {
        return;
      }
      setState(() {
        _error = 'Ошибка сохранения конфигурации: $error';
      });
    }
  }

  Future<void> _onChartPointerDown(
    Offset localPosition,
    List<RandomDomItem> sortedItems,
    Size chartSize,
    double delta,
  ) {
    final tappedChartIndex = _TaskDistributionChart.itemIndexAtPosition(
      items: sortedItems,
      localPosition: localPosition,
      size: chartSize,
    );
    if (tappedChartIndex == null) {
      return Future<void>.value();
    }
    final tappedItemId = sortedItems[tappedChartIndex].id;
    final tappedListId = _selectedListId;
    final tappedViewMode = _listViewMode;
    final updateFuture = _chartWeightUpdateFuture
        .catchError((Object _) {})
        .then<void>(
          (_) => _updateListItemWeightFromChart(
            listId: tappedListId,
            itemId: tappedItemId,
            expectedChartSignature: _chartItemsSignature(
              _chartSortedItems(_currentItems()),
            ),
            expectedViewMode: tappedViewMode,
            delta: delta,
          ),
        );
    _chartWeightUpdateFuture = updateFuture;
    return updateFuture;
  }

  void _handleChartPointerDown(
    Offset localPosition,
    List<RandomDomItem> sortedItems,
    Size chartSize,
    double delta,
  ) {
    unawaited(_onChartPointerDown(localPosition, sortedItems, chartSize, delta));
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'RandomDom',
      themeMode: ThemeMode.system,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: _selectedMood == 'bad' ? Colors.green : Colors.orange,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: _selectedMood == 'bad' ? Colors.blue : Colors.lime,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: Scaffold(
        appBar: AppBar(
          title: const Text('RandomDom'),
          actions: [
            IconButton(
              tooltip: 'Задачи',
              icon: const Icon(Icons.checklist),
              onPressed: _config == null ? null : () => _openTodoScreen(),
            ),
            IconButton(
              tooltip: 'Настройки настроения',
              icon: const Icon(Icons.tune),
              onPressed: _config == null || !_todoDataLoaded ? null : _configureMoodAdjustment,
            ),
            IconButton(
              tooltip: _selectedMood == 'bad'
                  ? 'Настроение: плохо. Переключить на хорошее'
                  : 'Настроение: хорошо. Переключить на плохое',
              icon: Icon(_selectedMood == 'bad' ? Icons.mood_bad : Icons.mood),
              onPressed: () {
                setState(() {
                  _selectedMood = _selectedMood == 'bad' ? 'neutral' : 'bad';
                  _status = _selectedMood == 'bad'
                      ? 'Настроение: плохо'
                      : 'Настроение: хорошо';
                });
                if (_todoDataLoaded) unawaited(_recordMood());
              },
            ),
          ],
        ),
        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
        floatingActionButton: _config == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(bottom: 32),
                child: SizedBox(
                  height: 64,
                  child: Builder(
                    builder: (context) => FloatingActionButton.extended(
                      onPressed: _isSelecting ? null : _selectRandom,
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      extendedPadding: const EdgeInsets.symmetric(horizontal: 24),
                      icon: _isSelecting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.casino, size: 28),
                      label: const Text(
                        'Выбрать',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: _config == null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_error != null)
                      Text(
                        _error!,
                        style: const TextStyle(color: Colors.red),
                      )
                    else
                      const Center(child: CircularProgressIndicator()),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _createDefaultConfig,
                      child: const Text('Создать config.json автоматически'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _loadDefaultConfig,
                      child: const Text('Повторить поиск'),
                    ),
                    if (_searchedConfigPaths.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Пути, где искали config.json:',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _searchedConfigPaths.length,
                          itemBuilder: (context, index) => Text('• ${_searchedConfigPaths[index]}'),
                        ),
                      ),
                    ],
                  ],
                )
              : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              _error!,
                              style: const TextStyle(color: Colors.red),
                            ),
                          ),
                        Text('Настроение: ${_selectedMood == 'bad' ? 'плохо' : 'хорошо'}'),
                        const SizedBox(height: 12),
                        Builder(
                          builder: (context) {
                            final items = _currentItems();
                            final hasBothCategories = items.any((item) => item.category == ItemCategory.fun) &&
                                items.any((item) => item.category == ItemCategory.serious);
                            final balance = TaskBalanceUtils.itemBalance(items);
                            final funShare = ((balance + 1.0) / 2.0 * 100).round();
                            final seriousShare = 100 - funShare;

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Баланс задач: ${TaskBalanceUtils.label(balance)}'),
                                const SizedBox(height: 4),
                                Text(
                                  'Серьёзные $seriousShare% / Весёлые $funShare%',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                Slider(
                                  value: balance.clamp(-1.0, 1.0),
                                  min: -1.0,
                                  max: 1.0,
                                  divisions: 20,
                                  label: TaskBalanceUtils.label(balance),
                                  onChanged: hasBothCategories
                                      ? (value) {
                                          _queueCategoryBalanceUpdate(value);
                                        }
                                      : null,
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        const Text('Список'),
                        DropdownButton<String>(
                          value: _selectedListId,
                          isExpanded: true,
                          items: _config!.lists.entries
                              .map(
                                (entry) => DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(entry.value.name),
                                ),
                              )
                              .toList(),
                          onChanged: (value) {
                            if (value != null) {
                              setState(() {
                                _selectedListId = value;
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _addList,
                              child: const Text('Добавить список'),
                            ),
                            OutlinedButton(
                              onPressed: _renameCurrentList,
                              child: const Text('Переименовать'),
                            ),
                            OutlinedButton(
                              onPressed: _deleteCurrentList,
                              child: const Text('Удалить список'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (_isSelecting && _rollingPreview != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text('Крутится: $_rollingPreview'),
                          ),
                        if (_status != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              _status!,
                              style: const TextStyle(color: Colors.green),
                            ),
                          ),
                        Row(
                          children: [
                            OutlinedButton(
                              onPressed: () {
                                setState(() {
                                  _showDebugLog = !_showDebugLog;
                                });
                              },
                              child: Text(_showDebugLog ? 'Скрыть логи' : 'Показать логи'),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: _runtimeLog.isEmpty
                                  ? null
                                  : () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: _runtimeLog.join('\n')),
                                      );
                                      if (!mounted) {
                                        return;
                                      }
                                      setState(() {
                                        _status = 'Логи скопированы в буфер обмена';
                                      });
                                    },
                              icon: const Icon(Icons.copy),
                              label: const Text('Копировать логи'),
                            ),
                          ],
                        ),
                        if (_showDebugLog)
                          Container(
                            margin: const EdgeInsets.only(top: 8, bottom: 8),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.grey.shade400),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            height: 120,
                            child: ListView(
                              children: _runtimeLog.reversed.take(20).map((line) => Text(line)).toList(),
                            ),
                          ),
                        if (_lastResult != null) ...[
                          Text('Результат: ${_describeResult()}'),
                          Text('Тип: ${_typeLabel(_lastResult!.item.type)}'),
                          Text('Вес: ${_lastResult!.item.weight.toStringAsFixed(2)}'),
                          const SizedBox(height: 8),
                          if (_lastTodo != null)
                            Card(
                              child: ListTile(
                                leading: const Icon(Icons.checklist),
                                title: Text(_lastTodo!.title),
                                subtitle: Text([
                                  if (_lastTodo!.startDate != null)
                                    'старт ${formatTodoDate(_lastTodo!.startDate!)}',
                                  if (_lastTodo!.dueDate != null)
                                    'срок ${formatTodoDate(_lastTodo!.dueDate!)}',
                                  if (_lastTodo!.repeat.isRepeating) repeatLabel(_lastTodo!.repeat),
                                ].join(' · ')),
                                trailing: IconButton(
                                  tooltip: 'Выполнено',
                                  icon: const Icon(Icons.check_circle_outline),
                                  onPressed: _completeLastTodo,
                                ),
                                onTap: () => _openTodoScreen(
                                  category: categoryKeyOf(_lastResult!.item.value),
                                ),
                              ),
                            ),
                          if (_lastTodo?.attachment != null && _lastTodo!.attachment!.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: _openTodoAttachment,
                              icon: const Icon(Icons.attach_file),
                              label: const Text('Открыть вложение'),
                            ),
                          if (_lastResult!.item.type != ItemType.text || _lastTodo == null)
                            ElevatedButton(
                              onPressed: _executeLastResult,
                              child: Text(_lastTodo == null
                                  ? 'Запустить сейчас'
                                  : _openButtonLabel(_lastResult!.item.type)),
                            ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              ElevatedButton(
                                onPressed: () async => _adjustWeight(-0.5),
                                child: const Text('- вес'),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: () async => _adjustWeight(0.5),
                                child: const Text('+ вес'),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            const Text(
                              'Элементы списка',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const Spacer(),
                            ElevatedButton(
                              onPressed: () => _upsertItem(index: null),
                              child: const Text('+ Добавить'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<_TodoListViewMode>(
                          segments: const [
                            ButtonSegment(
                              value: _TodoListViewMode.list,
                              label: Text('Список'),
                              icon: Icon(Icons.list),
                            ),
                            ButtonSegment(
                              value: _TodoListViewMode.chart,
                              label: Text('Круговая диаграмма'),
                              icon: Icon(Icons.pie_chart),
                            ),
                          ],
                          selected: {_listViewMode},
                          onSelectionChanged: (selection) {
                            setState(() {
                              _listViewMode = selection.first;
                            });
                          },
                        ),
                        if (_editingIndex != null)
                          Card(
                            margin: const EdgeInsets.only(top: 8, bottom: 8),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Редактирование элемента',
                                    style: TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 8),
                                  DropdownButtonFormField<ItemType>(
                                    initialValue: _editingType,
                                    decoration: const InputDecoration(labelText: 'Тип'),
                                    items: ItemType.values
                                        .map(
                                          (type) => DropdownMenuItem<ItemType>(
                                            value: type,
                                            child: Text(_typeLabel(type)),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (value) {
                                      if (value != null) {
                                        setState(() {
                                          _editingType = value;
                                        });
                                      }
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _editingValueController,
                                    decoration: const InputDecoration(labelText: 'Значение'),
                                  ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _editingWeightController,
                                    decoration: const InputDecoration(labelText: 'Вес'),
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  ),
                                  const SizedBox(height: 8),
                                  DropdownButtonFormField<ItemCategory>(
                                    initialValue: _editingCategory,
                                    decoration: const InputDecoration(labelText: 'Категория'),
                                    items: ItemCategory.values
                                        .map(
                                          (category) => DropdownMenuItem<ItemCategory>(
                                            value: category,
                                            child: Text(_categoryLabel(category)),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (value) {
                                      if (value != null) {
                                        setState(() {
                                          _editingCategory = value;
                                        });
                                      }
                                    },
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: _deleteInlineEdit,
                                        icon: const Icon(Icons.delete),
                                        label: const Text('Удалить'),
                                      ),
                                      const Spacer(),
                                      TextButton(
                                        onPressed: _cancelInlineEdit,
                                        child: const Text('Отмена'),
                                      ),
                                      const SizedBox(width: 8),
                                      ElevatedButton(
                                        onPressed: _saveInlineEdit,
                                        child: const Text('Сохранить'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: Builder(
                            builder: (context) {
                              final mediaQuery = MediaQuery.of(context);
                              final isWideAndroidWindow =
                                  Platform.isAndroid && mediaQuery.size.width > mediaQuery.size.height;
                              final listBottomPadding =
                                  (isWideAndroidWindow ? 136.0 : 16.0) + mediaQuery.padding.bottom;
                              final listRightPadding =
                                  (isWideAndroidWindow ? 180.0 : 0.0) + mediaQuery.padding.right;
                              final items = _currentItems();
                              if (items.isEmpty) {
                                return const Center(child: Text('Список пуст'));
                              }

                              if (_listViewMode == _TodoListViewMode.chart) {
                                final sortedItems = _chartSortedItems(items);
                                return SingleChildScrollView(
                                  padding: EdgeInsets.only(
                                    right: listRightPadding,
                                    bottom: listBottomPadding,
                                  ),
                                  child: Column(
                                    children: [
                                      const SizedBox(height: 8),
                                      SizedBox(
                                        width: 260,
                                        height: 260,
                                        child: LayoutBuilder(
                                          builder: (context, constraints) => Listener(
                                            behavior: HitTestBehavior.opaque,
                                            onPointerDown: (event) {
                                              final isTapPointer = event.kind == PointerDeviceKind.touch ||
                                                  event.kind == PointerDeviceKind.stylus ||
                                                  event.kind == PointerDeviceKind.invertedStylus;
                                              if (isTapPointer) {
                                                if (!_activeChartTapPointers.add(event.pointer)) {
                                                  return;
                                                }
                                                _handleChartPointerDown(
                                                  event.localPosition,
                                                  sortedItems,
                                                  constraints.biggest,
                                                  1.0,
                                                );
                                                return;
                                              }
                                              final weightDelta = (event.buttons & kPrimaryButton) != 0
                                                  ? 1.0
                                                  : (event.buttons & kSecondaryButton) != 0
                                                  ? -1.0
                                                  : null;
                                              if (weightDelta == null) {
                                                return;
                                              }
                                              _handleChartPointerDown(
                                                event.localPosition,
                                                sortedItems,
                                                constraints.biggest,
                                                weightDelta,
                                              );
                                            },
                                            child: CustomPaint(
                                              key: _taskDistributionChartKey,
                                              painter: _TaskDistributionChart(items: sortedItems),
                                              child: const SizedBox.expand(),
                                            ),
                                            onPointerUp: (event) {
                                              _activeChartTapPointers.remove(event.pointer);
                                            },
                                            onPointerCancel: (event) {
                                              _activeChartTapPointers.remove(event.pointer);
                                            },
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: sortedItems.asMap().entries.map((entry) {
                                          final index = entry.key;
                                          final item = entry.value;
                                          return Chip(
                                            avatar: CircleAvatar(
                                              backgroundColor: _TaskDistributionChart._colorForItem(item, index),
                                              child: const SizedBox.shrink(),
                                            ),
                                            label: Text('${item.value} (${item.weight.toStringAsFixed(2)})'),
                                          );
                                        }).toList(),
                                      ),
                                    ],
                                  ),
                                );
                              }

                              return ListView.separated(
                                padding: EdgeInsets.only(
                                  right: listRightPadding,
                                  bottom: listBottomPadding,
                                ),
                                itemCount: items.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final item = items[index];
                                  return ListTile(
                                    onTap: () => _editItem(index),
                                    title: Text(item.value),
                                    subtitle: Text(
                                      'тип=${_typeLabel(item.type)} · категория=${_categoryLabel(item.category)} · вес=${item.weight.toStringAsFixed(2)}',
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Редактировать',
                                          onPressed: () => _editItem(index),
                                          icon: const Icon(Icons.edit),
                                        ),
                                        IconButton(
                                          tooltip: 'Удалить',
                                          onPressed: () => _deleteItem(item.id),
                                          icon: const Icon(Icons.delete),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }
}

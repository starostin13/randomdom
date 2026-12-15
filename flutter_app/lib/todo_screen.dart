import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'domain/todo_csv.dart';
import 'domain/todo_logic.dart';
import 'domain/todo_models.dart';
import 'domain/todo_sync.dart';

final Random _idRandom = Random.secure();
String newTodoId() => 'todo_${List.generate(16, (_) => _idRandom.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';

String formatTodoDate(DateTime date) {
  String two(int v) => v.toString().padLeft(2, '0');
  final local = date.toLocal();
  final hasTime = local.hour != 0 || local.minute != 0;
  final day = '${two(local.day)}.${two(local.month)}.${local.year}';
  return hasTime ? '$day ${two(local.hour)}:${two(local.minute)}' : day;
}

String repeatLabel(RepeatRule rule) {
  return switch (rule.type) {
    RepeatType.none => 'Не повторять',
    RepeatType.daily => 'Каждый день',
    RepeatType.weekly => 'Каждую неделю',
    RepeatType.monthly => 'Каждый месяц',
    RepeatType.yearly => 'Каждый год',
    RepeatType.everyNDays => 'Каждые ${rule.interval} дн.',
  };
}

class TodoScreen extends StatefulWidget {
  const TodoScreen({
    super.key,
    required this.initialTodos,
    required this.categories,
    required this.onChanged,
    required this.syncUrl,
    required this.syncToken,
    required this.syncWifiOnly,
    required this.onConfigureSync,
    required this.onSync,
    this.initialCategory,
  });

  final List<TodoItem> initialTodos;
  final List<String> categories;
  final String? initialCategory;
  final Future<void> Function(List<TodoItem> todos) onChanged;
  final String syncUrl;
  final String syncToken;
  final bool syncWifiOnly;
  final Future<void> Function(String url, String token, bool wifiOnly) onConfigureSync;
  final Future<List<TodoItem>> Function() onSync;

  @override
  State<TodoScreen> createState() => _TodoScreenState();
}

class _TodoScreenState extends State<TodoScreen> {
  late List<TodoItem> _todos = List.of(widget.initialTodos);
  String? _filter;
  bool _showCompleted = false;
  bool _syncing = false;
  late String _syncUrl = widget.syncUrl;
  late String _syncToken = widget.syncToken;
  late bool _syncWifiOnly = widget.syncWifiOnly;
  final _syncUrlController = TextEditingController();
  final _syncTokenController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filter = widget.initialCategory;
  }

  @override
  void dispose() {
    _syncUrlController.dispose();
    _syncTokenController.dispose();
    super.dispose();
  }

  List<String> get _categories =>
      collectCategories(widget.categories, _todos.map((t) => t.category));

  Future<void> _update(List<TodoItem> todos) async {
    setState(() => _todos = todos);
    await widget.onChanged(todos);
  }

  void _message(String text, {bool offerSyncSettings = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      action: offerSyncSettings
          ? SnackBarAction(label: 'Настройки', onPressed: _configureSync)
          : null,
    ));
  }

  Future<void> _configureSync({String? initialError}) async {
    _syncUrlController.text = _syncUrl;
    _syncTokenController.text = _syncToken;
    var error = initialError;
    var wifiOnly = _syncWifiOnly;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, update) => AlertDialog(
        title: const Text('Синхронизация'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _syncUrlController, decoration: InputDecoration(labelText: 'URL сервера', errorText: error)),
            TextField(controller: _syncTokenController, obscureText: true, decoration: const InputDecoration(labelText: 'Ключ')),
            if (defaultTargetPlatform == TargetPlatform.android)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Только по Wi-Fi'),
                value: wifiOnly,
                onChanged: (value) => update(() => wifiOnly = value),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          ElevatedButton(
            onPressed: () {
              try {
                parseSyncSettings(_syncUrlController.text, _syncTokenController.text);
                Navigator.pop(context, true);
              } on SyncSettingsException catch (exception) {
                update(() => error = exception.message);
              }
            },
            child: const Text('Сохранить'),
          ),
        ],
      )),
    );
    if (saved == true) {
      final url = _syncUrlController.text.trim();
      final token = _syncTokenController.text;
      try {
        await widget.onConfigureSync(url, token, wifiOnly);
        _syncUrl = url;
        _syncToken = token;
        _syncWifiOnly = wifiOnly;
      } catch (exception) {
        if (mounted) _message('Ошибка сохранения настроек: $exception');
      }
    }
  }

  Future<void> _synchronize() async {
    if (_syncUrl.isEmpty) {
      await _configureSync();
      if (_syncUrl.isEmpty || !mounted) return;
    }
    setState(() => _syncing = true);
    try {
      final todos = await widget.onSync();
      if (!mounted) return;
      setState(() => _todos = todos);
      _message('Синхронизация завершена');
    } on SyncSettingsException catch (exception) {
      if (!mounted) return;
      setState(() => _syncing = false);
      await _configureSync(initialError: exception.message);
    } catch (exception) {
      if (mounted) _message('Ошибка синхронизации: $exception', offerSyncSettings: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _complete(TodoItem todo) async {
    if (todo.completed) {
      await _update([
        for (final t in _todos)
          if (t.id == todo.id) t.copyWith(completed: false, clearCompletedAt: true) else t,
      ]);
      return;
    }
    final result = completeTodo(_todos, todo.id, DateTime.now(), newTodoId);
    await _update(result.todos);
    if (result.next != null) {
      _message('Создана следующая задача: ${repeatLabel(todo.repeat)}');
    }
  }

  Future<void> _delete(TodoItem todo) async {
    final ids = {todo.id, ..._todos.where((t) => t.parentId == todo.id).map((t) => t.id)};
    await _update([
      for (final t in _todos)
        if (ids.contains(t.id)) t.copyWith(deleted: true) else t,
    ]);
  }

  Future<void> _edit({TodoItem? todo, String? parentId}) async {
    final parent = parentId == null ? null : _todos.firstWhere((t) => t.id == parentId);
    final result = await showDialog<TodoItem>(
      context: context,
      builder: (context) => _TodoEditDialog(
        todo: todo,
        parent: parent,
        categories: _categories,
        defaultCategory: parent?.category ?? _filter,
      ),
    );
    if (result == null) {
      return;
    }
    final exists = _todos.any((t) => t.id == result.id);
    await _update(exists
        ? [for (final t in _todos) if (t.id == result.id) result else t]
        : [..._todos, result]);
  }

  Future<void> _import() async {
    final controller = TextEditingController();
    final path = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Импорт из Microsoft To Do'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'Путь к CSV-файлу'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Импорт'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (path == null || path.isEmpty) {
      return;
    }
    try {
      final text = await File(path).readAsString();
      final result = importMicrosoftTodoCsv(text, newId: newTodoId, now: DateTime.now());
      await _update([..._todos, ...result.todos]);
      _message('Импортировано: ${result.todos.length}, пропущено: ${result.skipped}');
    } catch (exception) {
      _message('Ошибка импорта: $exception');
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final top = _todos
        .where((t) =>
            !t.deleted &&
            !t.isSubtask &&
            (_filter == null || t.category == _filter) &&
            (_showCompleted || !t.completed))
        .toList()
      ..sort((a, b) {
        if (a.completed != b.completed) {
          return a.completed ? 1 : -1;
        }
        final hiddenA = !isVisible(a, now) && !a.completed;
        final hiddenB = !isVisible(b, now) && !b.completed;
        if (hiddenA != hiddenB) {
          return hiddenA ? 1 : -1;
        }
        return compareTodos(a, b);
      });

    return PopScope(
      canPop: !_syncing,
      child: AbsorbPointer(
        absorbing: _syncing,
        child: Scaffold(
      appBar: AppBar(
        title: const Text('Задачи'),
        actions: [
          IconButton(
            tooltip: 'Настройки синхронизации',
            icon: const Icon(Icons.settings),
            onPressed: _configureSync,
          ),
          IconButton(
            tooltip: 'Синхронизировать',
            icon: _syncing ? const CircularProgressIndicator() : const Icon(Icons.sync),
            onPressed: _synchronize,
          ),
          IconButton(
            tooltip: _showCompleted ? 'Скрыть выполненные' : 'Показать выполненные',
            icon: Icon(_showCompleted ? Icons.visibility : Icons.visibility_off),
            onPressed: () => setState(() => _showCompleted = !_showCompleted),
          ),
          IconButton(
            tooltip: 'Импорт из Microsoft To Do (CSV)',
            icon: const Icon(Icons.file_upload),
            onPressed: _import,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Добавить задачу',
        onPressed: () => _edit(),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: DropdownButtonFormField<String?>(
              initialValue: _filter,
              decoration: const InputDecoration(labelText: 'Категория'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('Все')),
                for (final c in _categories) DropdownMenuItem<String?>(value: c, child: Text(c)),
              ],
              onChanged: (value) => setState(() => _filter = value),
            ),
          ),
          Expanded(
            child: top.isEmpty
                ? const Center(child: Text('Задач нет'))
                : ListView(
                    padding: const EdgeInsets.only(bottom: 88),
                    children: [
                      for (final todo in top) ...[
                        _tile(todo, now),
                        for (final sub in _todos.where(
                            (t) => t.parentId == todo.id && !t.deleted && (_showCompleted || !t.completed)))
                          Padding(
                            padding: const EdgeInsets.only(left: 32),
                            child: _tile(sub, now),
                          ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
        ),
      ),
    );
  }

  Widget _tile(TodoItem todo, DateTime now) {
    final hidden = !isVisible(todo, now) && !todo.completed;
    final subs = _todos.where((t) => t.parentId == todo.id && !t.deleted).toList();
    final parts = <String>[
      if (!todo.isSubtask) todo.category,
      if (todo.startDate != null) 'старт ${formatTodoDate(todo.startDate!)}',
      if (todo.dueDate != null) 'срок ${formatTodoDate(todo.dueDate!)}',
      if (todo.repeat.isRepeating) repeatLabel(todo.repeat),
      if (todo.attachment != null && todo.attachment!.isNotEmpty) 'вложение',
      if (subs.isNotEmpty) 'шаги ${subs.where((s) => s.completed).length}/${subs.length}',
    ];
    return ListTile(
      enabled: true,
      leading: Checkbox(value: todo.completed, onChanged: (_) => _complete(todo)),
      title: Text(
        todo.title,
        style: TextStyle(
          decoration: todo.completed ? TextDecoration.lineThrough : null,
          color: hidden ? Theme.of(context).disabledColor : null,
        ),
      ),
      subtitle: Text(parts.join(' · ')),
      onTap: () => _edit(todo: todo),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!todo.isSubtask)
            IconButton(
              tooltip: 'Добавить подзадачу',
              icon: const Icon(Icons.subdirectory_arrow_right),
              onPressed: () => _edit(parentId: todo.id),
            ),
          IconButton(
            tooltip: 'Удалить',
            icon: const Icon(Icons.delete),
            onPressed: () => _delete(todo),
          ),
        ],
      ),
    );
  }
}

class _TodoEditDialog extends StatefulWidget {
  const _TodoEditDialog({
    required this.todo,
    required this.parent,
    required this.categories,
    required this.defaultCategory,
  });

  final TodoItem? todo;
  final TodoItem? parent;
  final List<String> categories;
  final String? defaultCategory;

  @override
  State<_TodoEditDialog> createState() => _TodoEditDialogState();
}

class _TodoEditDialogState extends State<_TodoEditDialog> {
  late final _title = TextEditingController(text: widget.todo?.title ?? '');
  late final _notes = TextEditingController(text: widget.todo?.notes ?? '');
  late final _category = TextEditingController(
    text: widget.todo?.category ?? widget.defaultCategory ?? '',
  );
  late final _attachment = TextEditingController(text: widget.todo?.attachment ?? '');
  late final _interval = TextEditingController(
    text: (widget.todo?.repeat.interval ?? 2).toString(),
  );
  late DateTime? _start = widget.todo?.startDate;
  late DateTime? _due = widget.todo?.dueDate;
  late RepeatType _repeat = widget.todo?.repeat.type ?? RepeatType.none;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _category.dispose();
    _attachment.dispose();
    _interval.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDate(DateTime? current) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null) {
      return current;
    }
    if (!mounted) {
      return current;
    }
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current ?? DateTime(now.year, now.month, now.day)),
    );
    return DateTime(date.year, date.month, date.day, time?.hour ?? 0, time?.minute ?? 0);
  }

  Widget _dateRow(String label, DateTime? value, ValueChanged<DateTime?> onChanged) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: () async => onChanged(await _pickDate(value)),
            child: Text(value == null ? label : '$label: ${formatTodoDate(value)}'),
          ),
        ),
        if (value != null)
          IconButton(icon: const Icon(Icons.clear), onPressed: () => onChanged(null)),
      ],
    );
  }

  void _save() {
    final title = _title.text.trim();
    final category = categoryKeyOf(widget.parent?.category ?? _category.text);
    if (title.isEmpty || category.isEmpty) {
      setState(() => _error = 'Название и категория обязательны');
      return;
    }
    if (_start != null && _due != null && _due!.isBefore(_start!)) {
      setState(() => _error = 'Срок раньше даты начала');
      return;
    }
    final interval = int.tryParse(_interval.text.trim()) ?? 0;
    if (_repeat == RepeatType.everyNDays && interval < 1) {
      setState(() => _error = 'Интервал должен быть ≥ 1');
      return;
    }
    final rule = RepeatRule(type: _repeat, interval: _repeat == RepeatType.everyNDays ? interval : 1);
    final attachment = _attachment.text.trim();
    final now = DateTime.now().toUtc();
    final existing = widget.todo;
    final todo = existing == null
        ? TodoItem(
            id: newTodoId(),
            title: title,
            category: category,
            notes: _notes.text.trim(),
            startDate: _start,
            dueDate: _due,
            attachment: attachment.isEmpty ? null : attachment,
            repeat: widget.parent == null ? rule : RepeatRule.none,
            parentId: widget.parent?.id,
            createdAt: now,
            updatedAt: now,
          )
        : existing.copyWith(
            title: title,
            category: category,
            notes: _notes.text.trim(),
            startDate: _start,
            clearStartDate: _start == null,
            dueDate: _due,
            clearDueDate: _due == null,
            attachment: attachment,
            clearAttachment: attachment.isEmpty,
            repeat: existing.isSubtask ? RepeatRule.none : rule,
          );
    Navigator.pop(context, todo);
  }

  @override
  Widget build(BuildContext context) {
    final isSub = widget.parent != null || (widget.todo?.isSubtask ?? false);
    return AlertDialog(
      title: Text(widget.todo == null ? (isSub ? 'Новая подзадача' : 'Новая задача') : 'Задача'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _title, decoration: const InputDecoration(labelText: 'Название')),
            if (!isSub)
              TextField(
                controller: _category,
                decoration: const InputDecoration(labelText: 'Категория'),
              ),
            if (!isSub && widget.categories.isNotEmpty)
              Wrap(
                spacing: 6,
                children: [
                  for (final c in widget.categories.take(20))
                    ActionChip(
                      label: Text(c),
                      onPressed: () => setState(() => _category.text = c),
                    ),
                ],
              ),
            TextField(
              controller: _notes,
              decoration: const InputDecoration(labelText: 'Заметки'),
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            _dateRow('Дата начала', _start, (v) => setState(() => _start = v)),
            _dateRow('Срок', _due, (v) => setState(() => _due = v)),
            TextField(
              controller: _attachment,
              decoration: const InputDecoration(labelText: 'Вложение (путь к файлу или ссылка)'),
            ),
            if (!isSub) ...[
              DropdownButtonFormField<RepeatType>(
                initialValue: _repeat,
                decoration: const InputDecoration(labelText: 'Повтор'),
                items: [
                  for (final type in RepeatType.values)
                    DropdownMenuItem(
                      value: type,
                      child: Text(repeatLabel(RepeatRule(type: type, interval: 0))
                          .replaceAll('Каждые 0 дн.', 'Каждые N дней')),
                    ),
                ],
                onChanged: (value) => setState(() => _repeat = value ?? RepeatType.none),
              ),
              if (_repeat == RepeatType.everyNDays)
                TextField(
                  controller: _interval,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'N (дней)'),
                ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        ElevatedButton(onPressed: _save, child: const Text('Сохранить')),
      ],
    );
  }
}

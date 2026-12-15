enum RepeatType { none, daily, weekly, monthly, yearly, everyNDays }

class RepeatRule {
  const RepeatRule({this.type = RepeatType.none, this.interval = 1});

  final RepeatType type;
  final int interval;

  static const none = RepeatRule();

  bool get isRepeating => type != RepeatType.none;

  factory RepeatRule.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return RepeatRule.none;
    }
    final name = json['type'] as String? ?? 'none';
    final type = RepeatType.values.firstWhere(
      (value) => value.name == name,
      orElse: () => RepeatType.none,
    );
    final interval = (json['interval'] as num?)?.toInt() ?? 1;
    return RepeatRule(type: type, interval: interval < 1 ? 1 : interval);
  }

  Map<String, dynamic> toJson() => {'type': type.name, 'interval': interval};
}

class TodoItem {
  const TodoItem({
    required this.id,
    required this.title,
    required this.category,
    required this.createdAt,
    required this.updatedAt,
    this.notes = '',
    this.startDate,
    this.dueDate,
    this.attachment,
    this.repeat = RepeatRule.none,
    this.completed = false,
    this.completedAt,
    this.parentId,
    this.deleted = false,
  });

  final String id;
  final String title;

  /// Normalized category key (see [categoryKeyOf]).
  final String category;
  final String notes;
  final DateTime? startDate;
  final DateTime? dueDate;
  final String? attachment;
  final RepeatRule repeat;
  final bool completed;
  final DateTime? completedAt;
  final String? parentId;
  final bool deleted;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isSubtask => parentId != null;

  factory TodoItem.fromJson(Map<String, dynamic> json) {
    DateTime? date(String key) {
      final raw = json[key] as String?;
      return raw == null || raw.isEmpty ? null : DateTime.tryParse(raw);
    }

    final created = date('created_at') ?? DateTime.fromMillisecondsSinceEpoch(0);
    return TodoItem(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      category: json['category'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      startDate: date('start_date'),
      dueDate: date('due_date'),
      attachment: json['attachment'] as String?,
      repeat: RepeatRule.fromJson(json['repeat'] as Map<String, dynamic>?),
      completed: json['completed'] as bool? ?? false,
      completedAt: date('completed_at'),
      parentId: json['parent_id'] as String?,
      deleted: json['deleted'] as bool? ?? false,
      createdAt: created,
      updatedAt: date('updated_at') ?? created,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category,
        'notes': notes,
        'start_date': startDate?.toUtc().toIso8601String(),
        'due_date': dueDate?.toUtc().toIso8601String(),
        'attachment': attachment,
        'repeat': repeat.toJson(),
        'completed': completed,
        'completed_at': completedAt?.toUtc().toIso8601String(),
        'parent_id': parentId,
        'deleted': deleted,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  TodoItem copyWith({
    String? title,
    String? category,
    String? notes,
    DateTime? startDate,
    bool clearStartDate = false,
    DateTime? dueDate,
    bool clearDueDate = false,
    String? attachment,
    bool clearAttachment = false,
    RepeatRule? repeat,
    bool? completed,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    bool? deleted,
    DateTime? updatedAt,
  }) {
    return TodoItem(
      id: id,
      title: title ?? this.title,
      category: category ?? this.category,
      notes: notes ?? this.notes,
      startDate: clearStartDate ? null : (startDate ?? this.startDate),
      dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
      attachment: clearAttachment ? null : (attachment ?? this.attachment),
      repeat: repeat ?? this.repeat,
      completed: completed ?? this.completed,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      parentId: parentId,
      deleted: deleted ?? this.deleted,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
    );
  }
}

class MoodEntry {
  const MoodEntry({required this.mood, required this.at});

  final String mood;
  final DateTime at;

  factory MoodEntry.fromJson(Map<String, dynamic> json) => MoodEntry(
        mood: json['mood'] as String? ?? 'neutral',
        at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime.now(),
      );

  Map<String, dynamic> toJson() => {'mood': mood, 'at': at.toUtc().toIso8601String()};
}

class TodoStoreData {
  const TodoStoreData({
    this.todos = const [],
    this.moodLog = const [],
    this.syncUrl = '',
    this.syncToken = '',
    this.syncWifiOnly = false,
    this.moodAdjustmentEnabled = false,
    this.lastSync,
  });

  final List<TodoItem> todos;
  final List<MoodEntry> moodLog;

  /// Empty string disables synchronization.
  final String syncUrl;
  final String syncToken;
  final bool syncWifiOnly;
  final bool moodAdjustmentEnabled;

  /// Local time of the last successful sync, recorded in UTC.
  final String? lastSync;

  factory TodoStoreData.fromJson(Map<String, dynamic> json) {
    final settings = json['settings'] as Map<String, dynamic>? ?? {};
    return TodoStoreData(
      todos: (json['todos'] as List<dynamic>? ?? [])
          .map((e) => TodoItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      moodLog: (json['mood_log'] as List<dynamic>? ?? [])
          .map((e) => MoodEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
      syncUrl: settings['sync_url'] as String? ?? '',
      syncToken: settings['sync_token'] as String? ?? '',
      syncWifiOnly: settings['sync_wifi_only'] as bool? ?? false,
      moodAdjustmentEnabled: settings['mood_adjustment_enabled'] as bool? ?? false,
      lastSync: settings['last_sync'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'schema_version': 1,
        'settings': {
          'sync_url': syncUrl,
          'sync_token': syncToken,
          'sync_wifi_only': syncWifiOnly,
          'mood_adjustment_enabled': moodAdjustmentEnabled,
          'last_sync': lastSync,
        },
        'todos': todos.map((e) => e.toJson()).toList(),
        'mood_log': moodLog.map((e) => e.toJson()).toList(),
      };

  TodoStoreData copyWith({
    List<TodoItem>? todos,
    List<MoodEntry>? moodLog,
    String? syncUrl,
    String? syncToken,
    bool? syncWifiOnly,
    bool? moodAdjustmentEnabled,
    String? lastSync,
  }) {
    return TodoStoreData(
      todos: todos ?? this.todos,
      moodLog: moodLog ?? this.moodLog,
      syncUrl: syncUrl ?? this.syncUrl,
      syncToken: syncToken ?? this.syncToken,
      syncWifiOnly: syncWifiOnly ?? this.syncWifiOnly,
      moodAdjustmentEnabled: moodAdjustmentEnabled ?? this.moodAdjustmentEnabled,
      lastSync: lastSync ?? this.lastSync,
    );
  }
}

/// Items with the same text in different lists share one category.
String categoryKeyOf(String itemValue) => itemValue.trim().toLowerCase();

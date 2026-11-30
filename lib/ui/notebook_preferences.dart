import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

enum NotebookAccent { copper, blue, green }

class NotebookPreferences {
  const NotebookPreferences({
    this.themeMode = ThemeMode.system,
    this.accent = NotebookAccent.copper,
    this.fontSize = 16,
    this.autoSync = true,
    this.syncMinutes = 3,
    this.newNotesInCloud = true,
  });

  final ThemeMode themeMode;
  final NotebookAccent accent;
  final double fontSize;
  final bool autoSync, newNotesInCloud;
  final int syncMinutes;

  factory NotebookPreferences.decode(String? value) {
    if (value == null) return const NotebookPreferences();
    try {
      final fields = jsonDecode(value) as Map<String, dynamic>;
      final minutes = fields['syncMinutes'];
      final size = fields['fontSize'];
      return NotebookPreferences(
        themeMode: ThemeMode.values.firstWhere(
          (item) => item.name == fields['theme'],
          orElse: () => ThemeMode.system,
        ),
        accent: NotebookAccent.values.firstWhere(
          (item) => item.name == fields['accent'],
          orElse: () => NotebookAccent.copper,
        ),
        fontSize: size is num && size >= 13 && size <= 22
            ? size.toDouble()
            : 16,
        syncMinutes: const {1, 3, 5, 15}.contains(minutes) ? minutes as int : 3,
        autoSync: fields['autoSync'] != false,
        newNotesInCloud: fields['newNotesInCloud'] != false,
      );
    } catch (_) {
      return const NotebookPreferences();
    }
  }

  String encode() => jsonEncode({
    'theme': themeMode.name,
    'accent': accent.name,
    'fontSize': fontSize,
    'autoSync': autoSync,
    'syncMinutes': syncMinutes,
    'newNotesInCloud': newNotesInCloud,
  });

  NotebookPreferences copyWith({
    ThemeMode? themeMode,
    NotebookAccent? accent,
    double? fontSize,
    bool? autoSync,
    int? syncMinutes,
    bool? newNotesInCloud,
  }) => NotebookPreferences(
    themeMode: themeMode ?? this.themeMode,
    accent: accent ?? this.accent,
    fontSize: fontSize ?? this.fontSize,
    autoSync: autoSync ?? this.autoSync,
    syncMinutes: syncMinutes ?? this.syncMinutes,
    newNotesInCloud: newNotesInCloud ?? this.newNotesInCloud,
  );
}

class PreferencesDialog extends StatefulWidget {
  const PreferencesDialog({
    super.key,
    required this.initial,
    required this.connected,
    required this.onDisconnect,
  });

  final NotebookPreferences initial;
  final bool connected;
  final VoidCallback onDisconnect;

  @override
  State<PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends State<PreferencesDialog> {
  late NotebookPreferences draft = widget.initial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FDialog(
      semanticsLabel: '设置',
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '设置',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 20),
              _choices(
                '主题',
                const {
                  ThemeMode.system: '跟随系统',
                  ThemeMode.light: '浅色',
                  ThemeMode.dark: '深色',
                },
                draft.themeMode,
                (value) =>
                    setState(() => draft = draft.copyWith(themeMode: value)),
              ),
              _choices(
                '强调色',
                const {
                  NotebookAccent.copper: '暖橙',
                  NotebookAccent.blue: '湖蓝',
                  NotebookAccent.green: '青绿',
                },
                draft.accent,
                (value) =>
                    setState(() => draft = draft.copyWith(accent: value)),
              ),
              _choices(
                '正文字号',
                {14.0: '14', 16.0: '16', 18.0: '18', 20.0: '20'},
                draft.fontSize,
                (value) =>
                    setState(() => draft = draft.copyWith(fontSize: value)),
              ),
              const SizedBox(height: 8),
              const Divider(),
              const SizedBox(height: 15),
              Text(
                '小米云',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              FSwitch(
                value: draft.autoSync,
                label: const Text('自动双向同步'),
                onChange: (value) =>
                    setState(() => draft = draft.copyWith(autoSync: value)),
              ),
              const SizedBox(height: 12),
              FSwitch(
                value: draft.newNotesInCloud,
                label: const Text('连接后将新笔记同步到小米云'),
                onChange: (value) => setState(
                  () => draft = draft.copyWith(newNotesInCloud: value),
                ),
              ),
              const SizedBox(height: 12),
              if (draft.autoSync)
                _choices(
                  '检查更新',
                  const {1: '1 分钟', 3: '3 分钟', 5: '5 分钟', 15: '15 分钟'},
                  draft.syncMinutes,
                  (value) => setState(
                    () => draft = draft.copyWith(syncMinutes: value),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.connected ? '小米账号已连接' : '连接小米账号后开始同步',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  if (widget.connected)
                    FButton(
                      variant: FButtonVariant.ghost,
                      size: FButtonSizeVariant.sm,
                      mainAxisSize: MainAxisSize.min,
                      onPress: widget.onDisconnect,
                      child: const Text('断开…'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FButton(
                    variant: FButtonVariant.outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FButton(
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.pop(context, draft),
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choices<T>(
    String label,
    Map<T, String> options,
    T current,
    ValueChanged<T> onSelect,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 88,
          child: Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(label),
          ),
        ),
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final item in options.entries)
                FButton(
                  size: FButtonSizeVariant.sm,
                  mainAxisSize: MainAxisSize.min,
                  variant: current == item.key
                      ? FButtonVariant.primary
                      : FButtonVariant.outline,
                  onPress: () => onSelect(item.key),
                  child: Text(item.value),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

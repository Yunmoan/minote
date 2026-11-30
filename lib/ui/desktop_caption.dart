import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

class DesktopCaption extends StatefulWidget {
  const DesktopCaption({super.key});

  @override
  State<DesktopCaption> createState() => _DesktopCaptionState();
}

class _DesktopCaptionState extends State<DesktopCaption> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(_restoreState());
  }

  Future<void> _restoreState() async {
    final maximized = await windowManager.isMaximized();
    if (mounted) setState(() => _maximized = maximized);
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _CaptionButton(
        label: '最小化',
        icon: Icons.remove_rounded,
        onPress: windowManager.minimize,
      ),
      _CaptionButton(
        label: _maximized ? '还原窗口' : '最大化',
        icon: _maximized ? Icons.filter_none_rounded : Icons.crop_square,
        onPress: _maximized ? windowManager.unmaximize : windowManager.maximize,
      ),
      _CaptionButton(
        label: '关闭窗口',
        icon: Icons.close_rounded,
        onPress: windowManager.close,
        closing: true,
      ),
    ],
  );
}

class _CaptionButton extends StatelessWidget {
  const _CaptionButton({
    required this.label,
    required this.icon,
    required this.onPress,
    this.closing = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPress;
  final bool closing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: label,
      onPressed: onPress,
      icon: Icon(icon, size: 16),
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(40, 35)),
        fixedSize: const WidgetStatePropertyAll(Size(40, 35)),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(6)),
          ),
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        overlayColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.pressed)
              ? (closing ? colors.error : colors.surfaceContainerHigh)
              : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              closing &&
                  (states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.pressed))
              ? colors.onError
              : colors.onSurface,
        ),
      ),
    );
  }
}

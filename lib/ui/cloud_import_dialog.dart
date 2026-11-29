import 'dart:async';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/material.dart';

import '../cloud/xiaomi_notes.dart';
import '../cloud/xiaomi_web_session.dart';
import '../notes/note_store.dart';

class CloudImportDialog extends StatefulWidget {
  const CloudImportDialog({
    super.key,
    required this.store,
    required this.profileDirectory,
  });

  final NoteStore store;
  final String profileDirectory;

  @override
  State<CloudImportDialog> createState() => _CloudImportDialogState();
}

class _CloudImportDialogState extends State<CloudImportDialog> {
  XiaomiWebSession? _session;
  StreamSubscription<WebviewLoadError>? _loadErrors;
  CloudImportProgress? _progress;
  Timer? _autoRead;
  bool _triedLanding = false;
  String? _error;
  bool _opening = false;
  bool _saving = false;

  Future<void> _open() async {
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final session = await XiaomiWebSession.open(
        profileDirectory: widget.profileDirectory,
      );
      if (!mounted) {
        await _close(session);
        return;
      }
      _session = session;
      _triedLanding = false;
      session.navigation.addListener(_onNavigation);
      _onNavigation();
      _loadErrors = session.onLoadError.listen((_) {
        if (mounted && _session == session && _progress == null) {
          setState(() => _error = '小米页面加载失败。可在小米窗口重载，或关闭后重新打开。');
        }
      });
      unawaited(
        session.onClose.then((_) {
          if (!mounted || _session != session) return;
          session.navigation.removeListener(_onNavigation);
          _autoRead?.cancel();
          unawaited(_loadErrors?.cancel());
          _loadErrors = null;
          setState(() => _session = null);
        }),
      );
    } on CloudImportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开小米窗口，请检查系统网页组件和网络后重试。');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _onNavigation() {
    final session = _session;
    if (session == null || !session.isOnNotesPage) {
      _triedLanding = false;
      _autoRead?.cancel();
      return;
    }
    if (_triedLanding || _progress != null || (_autoRead?.isActive ?? false)) {
      return;
    }
    _autoRead = Timer(const Duration(milliseconds: 650), () {
      if (mounted && session.isOnNotesPage) {
        unawaited(_pull(automatic: true));
      }
    });
  }

  Future<void> _pull({bool automatic = false}) async {
    final session = _session;
    if (session == null || _progress != null) return;
    _autoRead?.cancel();
    _triedLanding = true;
    setState(() {
      _error = null;
      _progress = const CloudImportProgress();
    });
    try {
      await session.beginRead();
      final snapshot = await XiaomiNotes(session.read).fetch(
        cancelled: () => !mounted || session.isClosed,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      if (!mounted || session.isClosed) return;
      setState(() => _saving = true);
      await widget.store.replaceCloud(
        notes: snapshot.notes,
        folders: snapshot.folders,
      );
      await _close(session);
      if (mounted) Navigator.pop(context, snapshot);
    } on XiaomiSignInRequired catch (error) {
      if (mounted && !automatic) setState(() => _error = error.message);
    } on CloudImportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error, stack) {
      final stage = _saving ? '写入本机缓存' : '读取小米云笔记';
      debugPrint(
        'MiNote $stage ${error.runtimeType}\n${stack.toString().split('\n').take(5).join('\n')}',
      );
      if (mounted) {
        setState(() => _error = '$stage失败（${error.runtimeType}），可重新拉取。');
      }
    } finally {
      if (mounted) {
        setState(() {
          _progress = null;
          _saving = false;
        });
        _onNavigation();
      }
    }
  }

  Future<void> _close(XiaomiWebSession? session) async {
    try {
      await session?.close();
    } catch (_) {
      // The user may close the native window at the same time.
    }
  }

  @override
  void dispose() {
    _session?.navigation.removeListener(_onNavigation);
    _autoRead?.cancel();
    unawaited(_loadErrors?.cancel());
    unawaited(_close(_session));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _progress;
    final total = progress?.total;
    final status = switch ((progress, _opening, _session, _saving)) {
      (_, _, _, true) => '正在更新本机缓存…',
      (final current?, _, _, _) =>
        total == null ? '正在读取小米云列表…' : '正在读取正文 ${current.read} / $total',
      (_, true, _, _) => '正在打开小米网页…',
      (_, _, final session?, _) when !session.isClosed =>
        '完成登录后会自动拉取。也可以回到这里手动开始。',
      _ => '在小米官方窗口扫码，或使用小米账号登录。',
    };

    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('拉取小米云笔记'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('拉取云端笔记的文字和文件夹，保存在此设备供离线查看。私密和加密笔记会跳过。'),
              const SizedBox(height: 16),
              Text(status, style: theme.textTheme.bodySmall),
              if (progress != null || _opening) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: !_saving && total != null && total > 0
                      ? progress!.read / total
                      : null,
                ),
              ],
              if (_error case final message?) ...[
                const SizedBox(height: 12),
                Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          if (_session == null)
            FilledButton(
              onPressed: _opening || progress != null ? null : _open,
              child: const Text('打开小米登录'),
            )
          else
            FilledButton(
              onPressed: progress != null ? null : _pull,
              child: const Text('开始拉取'),
            ),
        ],
      ),
    );
  }
}

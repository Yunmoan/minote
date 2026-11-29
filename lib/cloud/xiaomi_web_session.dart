import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/foundation.dart';

import 'xiaomi_notes.dart';

/// An application-owned browser profile. Authentication stays inside the
/// official pages, and the bridge accepts only replies to pending note reads.
class XiaomiWebSession {
  XiaomiWebSession._(this._window) {
    _window.addJavaScriptMessageHandler(_messageName, _receive);
    unawaited(_window.onClose.then((_) => _finish()));
  }

  static const _origin = 'https://i.mi.com';
  static const _loginPage = '$_origin/note/h5#/';
  static const _messageName = 'minoteReadResult';
  static const _notesPageJs =
      '''
    location.origin === '$_origin' &&
    ['/note', '/note/', '/note/h5', '/note/h5/'].includes(location.pathname)
  ''';
  static final _detailPath = RegExp(r'^/note/v2/note/[a-zA-Z0-9_-]{1,160}/$');

  final Webview _window;
  final _pending = <String, Completer<Map<String, Object?>>>{};
  String? _documentToken;
  bool _closed = false;

  bool get isClosed => _closed;
  Future<void> get onClose => _window.onClose;
  Stream<WebviewLoadError> get onLoadError => _window.onLoadError;
  Listenable get navigation => _window.navigationState;
  bool get isOnNotesPage {
    final state = _window.navigationState.value;
    return !_closed &&
        !state.isLoading &&
        _isNotesUri(Uri.tryParse(state.url ?? ''));
  }

  static Future<XiaomiWebSession> open({
    required String profileDirectory,
  }) async {
    if (Platform.isWindows && !await WebviewWindow.isWebviewAvailable()) {
      throw const CloudImportException('小米登录需要 Microsoft Edge WebView2 运行时。');
    }
    final window = await WebviewWindow.create(
      configuration: CreateConfiguration(
        title: '小米账号登录',
        windowWidth: 1000,
        windowHeight: 700,
        titleBar: const TitleBarOptions(showNavigation: false),
        windows: WindowsWebviewOptions(
          userDataFolder: profileDirectory,
          denyCameraAndMicrophone: true,
        ),
      ),
    );
    final session = XiaomiWebSession._(window);
    try {
      await window.setOnUrlRequestCallback((url) {
        final uri = Uri.tryParse(url);
        return uri != null &&
            uri.scheme == 'https' &&
            uri.port == 443 &&
            uri.userInfo.isEmpty &&
            const {
              'i.mi.com',
              'account.xiaomi.com',
              'account.mi.com',
            }.contains(uri.host);
      });
      await window.launch(_loginPage);
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  Future<void> beginRead() async {
    if (_closed) throw _closedError;
    final token = _nonce();
    final tokenLiteral = jsonEncode(token);
    Object? initialized;
    try {
      initialized = await _window.evaluateJavaScript('''
        (() => {
          if (!($_notesPageJs)) return false;
          window[$tokenLiteral] = true;
          return true;
        })();
      ''');
    } catch (_) {
      if (_closed) throw _closedError;
    }
    if (initialized != true) {
      throw const XiaomiSignInRequired();
    }
    _documentToken = token;
  }

  Future<String> read(Uri path) async {
    if (_closed) throw _closedError;
    final token = _documentToken;
    if (token == null ||
        path.hasAuthority ||
        path.hasScheme ||
        path.hasFragment ||
        (path.path != '/note/v2/full/page' &&
            !_detailPath.hasMatch(path.path))) {
      throw const CloudImportException('小米云请求不属于当前导入会话。');
    }
    final request = path.replace(
      queryParameters: {
        ...path.queryParameters,
        'ts': DateTime.now().millisecondsSinceEpoch.toString(),
      },
    );
    final id = _nonce();
    final reply = Completer<Map<String, Object?>>();
    _pending[id] = reply;
    final result = reply.future.timeout(
      const Duration(seconds: 24),
      onTimeout: () {
        throw const CloudImportException('读取小米云超时，请检查网络后重试。');
      },
    );
    unawaited(
      _window
          .evaluateJavaScript('''
      (() => {
        if (!($_notesPageJs) || window[${jsonEncode(token)}] !== true) return false;
        const id = ${jsonEncode(id)};
        const send = (data) => window.desktopWebview.postMessage('$_messageName', { id, ...data });
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 20000);
        fetch(${jsonEncode(request.toString())}, {
          method: 'GET', credentials: 'same-origin', cache: 'no-store', redirect: 'error',
          signal: controller.signal, headers: { Accept: 'application/json' }
        }).then(async (response) => {
          if (!response.ok) { send({ status: response.status }); return; }
          const content = await response.text();
          if (content.length > 8 * 1024 * 1024) {
            send({ tooLarge: true });
            return;
          }
          send({ status: response.status, content });
        }).catch(() => send({ networkError: true })).finally(() => clearTimeout(timeout));
        return true;
      })();
    ''')
          .then<void>(
            (started) {
              if (started != true) {
                _fail(id, const CloudImportException('小米笔记页面已切换，请返回笔记页后重新拉取。'));
              }
            },
            onError: (Object error, StackTrace stack) {
              _fail(id, const CloudImportException('小米笔记窗口暂时无法读取，请重试。'));
            },
          ),
    );

    try {
      final payload = await result;
      if (payload['tooLarge'] == true) {
        throw const CloudImportException('一条小米云响应过大，请到官方页面查看。');
      }
      if (payload['networkError'] == true) {
        throw const CloudImportException('连接小米云失败，请检查网络后重试。');
      }
      final status = payload['status'];
      if (status == 401 || status == 403) {
        throw const XiaomiSignInRequired();
      }
      if (status == 429) {
        throw const CloudImportException('小米云暂时限制了请求频率，请稍后重试。');
      }
      final content = payload['content'];
      if (status != 200 ||
          content is! String ||
          content.length > 8 * 1024 * 1024) {
        throw const CloudImportException('小米云暂时无法返回笔记，请稍后重试。');
      }
      return content;
    } finally {
      _pending.remove(id);
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _finish();
    await _window.close();
  }

  void _receive(JavaScriptMessage message) {
    final uri = message.url;
    final payload = message.data;
    if (message.origin != _origin ||
        !_isNotesUri(uri) ||
        payload is! Map<String, Object?>) {
      return;
    }
    final id = payload['id'];
    if (id is String) _pending.remove(id)?.complete(payload);
  }

  static bool _isNotesUri(Uri? uri) =>
      uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'i.mi.com' &&
      uri.port == 443 &&
      const {'/note', '/note/', '/note/h5', '/note/h5/'}.contains(uri.path);

  void _fail(String requestId, CloudImportException error) =>
      _pending.remove(requestId)?.completeError(error);

  void _finish() {
    _closed = true;
    for (final answer in _pending.values) {
      answer.completeError(_closedError);
    }
    _pending.clear();
  }
}

class XiaomiSignInRequired extends CloudImportException {
  const XiaomiSignInRequired() : super('请在小米窗口完成登录和安全验证，再重新拉取。');
}

const _closedError = CloudImportException('小米窗口已关闭。');
final _secureRandom = Random.secure();

String _nonce() =>
    base64UrlEncode(List.generate(18, (_) => _secureRandom.nextInt(256)));

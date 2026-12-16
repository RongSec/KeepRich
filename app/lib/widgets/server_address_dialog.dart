import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../config.dart';
import '../services/api.dart';
import '../design.dart';
import '../pages/qr_scan.dart';

/// 服务端地址设置弹窗
///
/// 登录前后都能打开：本地联调时在模拟器里填 `10.0.2.2:28080`，
/// 真机填电脑局域网 IP（如 `192.168.1.8:28080`）。
Future<void> showServerAddressDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _ServerAddressDialog(),
  );
}

class _ServerAddressDialog extends StatefulWidget {
  const _ServerAddressDialog();

  @override
  State<_ServerAddressDialog> createState() => _ServerAddressDialogState();
}

class _ServerAddressDialogState extends State<_ServerAddressDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: AppConfig.serverHost);
  bool _busy = false;
  String? _result;
  bool _ok = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _result = null;
    });
    final err = await AppConfig.probe(_ctrl.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = err == null;
      _result = err ?? '连接成功，服务可用';
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    await AppConfig.setServerHost(_ctrl.text);
    ApiClient.instance.rebuild();
    if (!mounted) return;
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('服务端已切换到 ${AppConfig.serverHost}')),
    );
  }

  Future<void> _reset() async {
    await AppConfig.setServerHost(null);
    ApiClient.instance.rebuild();
    if (!mounted) return;
    setState(() {
      _ctrl.text = AppConfig.serverHost;
      _result = '已恢复平台默认地址';
      _ok = true;
    });
  }

  /// 扫码填入：Web 登录页会展示服务端地址二维码，扫完自动填并探测
  Future<void> _scan() async {
    final value = await scanServerQr(context);
    if (value == null || value.isEmpty || !mounted) return;
    setState(() {
      _ctrl.text = value;
      _result = null;
    });
    await _test();
  }

  @override
  Widget build(BuildContext context) {
    final errColor = Design.gain;
    final okColor = Design.loss;
    return Dialog(
      backgroundColor: Design.panel(context),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: Design.hairline(context), width: 0.6),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Design.accent(context).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.dns_outlined,
                        size: 19, color: Design.accent(context)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('服务端地址',
                        style: Design.title(context).copyWith(fontSize: 18)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: '关闭',
                    icon: Icon(Icons.close,
                        size: 20, color: Design.secondaryText(context)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _ctrl,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'API 地址',
                  hintText: 'https://xxx.app.workbuddy.host/?sharecode=XXXX',
                  prefixIcon: const Icon(Icons.link_outlined),
                  suffixIcon: kIsWeb
                      ? null
                      : IconButton(
                          tooltip: '扫码',
                          icon: const Icon(Icons.qr_code_scanner),
                          onPressed: _scan,
                        ),
                ),
              ),
              const SizedBox(height: 12),
              // 当前生效
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: Design.panelAlt(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: Design.hairline(context), width: 0.6),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('当前生效', style: Design.label(context)),
                    const SizedBox(height: 4),
                    Text(AppConfig.serverHost,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Design.body(context)
                            .copyWith(fontSize: 14)),
                    const SizedBox(height: 2),
                    Text('来源：${AppConfig.sourceLabel}',
                        style: Design.caption(context)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('快捷填入', style: Design.caption(context)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        _preset('模拟器', AppConfig.androidEmulatorHost),
                        _preset('本机', AppConfig.localhostHost),
                      ],
                    ),
                  ),
                ],
              ),
              if (_result != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: (_ok ? okColor : errColor).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: (_ok ? okColor : errColor)
                            .withValues(alpha: 0.45),
                        width: 0.8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _ok
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                        size: 16,
                        color: _ok ? okColor : errColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_result!,
                            style: Design.caption(context).copyWith(
                                color: _ok ? okColor : errColor,
                                fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              // 辅助操作：两列等宽
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        onPressed: _busy ? null : _reset,
                        child: const Text('恢复默认'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        onPressed: _busy ? null : _test,
                        child: const Text('测试连接'),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 主操作：两列等宽
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed:
                            _busy ? null : () => Navigator.pop(context),
                        child: const Text('取消'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: FilledButton(
                        onPressed: _busy ? null : _save,
                        child: const Text('保存'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preset(String label, String host) {
    return ActionChip(
      visualDensity: VisualDensity.compact,
      label: Text(label, style: const TextStyle(fontSize: 12)),
      onPressed: () => setState(() {
        _ctrl.text = host;
        _result = null;
      }),
    );
  }
}

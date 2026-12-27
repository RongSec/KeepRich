import '../glass.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../models.dart';
import '../services/api.dart';
import '../services/auth.dart';
import '../services/device_auth.dart';
import '../services/notify.dart';
import '../services/theme_controller.dart';
import '../services/updater.dart';
import '../services/web_updater.dart';
import '../design.dart';
import '../theme.dart';
import '../widgets/account_avatar.dart';
import '../utils/display_name.dart';
import '../widgets/server_address_dialog.dart';
import 'notification_settings_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// 「切换账号」：保留账号卡与设备凭据，只结束当前会话（R-15 ②）。
  Future<void> _confirmSwitchAccount(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('切换账号'),
        content: const Text('保留已记住的账号，回到登录页选择其他账号'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('切换账号')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await context.read<AuthState>().switchAccount();
    if (!context.mounted) return;
    context.go('/login');
  }

  /// 「退出登录」：确认文案与「切换账号」不同，退出会清卡与凭据（R-15 ①）。
  Future<void> _confirmLogout(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('退出后需要重新输入密码登录，账本数据不受影响。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('退出登录')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await context.read<AuthState>().logout();
    if (!context.mounted) return;
    context.go('/login');
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthState>().user;
    final notify = context.watch<NotifyService>();
    final theme = context.watch<ThemeController>();
    final unreadCount = notify.unreadCount;
    return Scaffold(
      appBar: GlassAppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // ── 账号卡片（独立卡，仿参考图顶部服务卡）──
          GlassPanel(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                // 用 AccountAvatar：有头像图（网络/data URI）就显示图，否则首字兜底
                AccountAvatar(
                  avatar: user?.avatar ?? '',
                  nickname: user?.nickname ?? '',
                  username: user?.username ?? '',
                  size: 60,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          displayName(
                              user?.nickname ?? '', user?.username ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(user?.email ?? user?.phone ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: '编辑资料',
                    onPressed: () => context.push('/security')),
              ],
            ),
          ),

          // ── 通用 ──
          const _SectionLabel('外观与通用'),
          _GroupCard(children: [
            _ThemeTile(theme: theme),
            _Tile(
              icon: Icons.dns_outlined,
              title: '服务端地址',
              subtitle: AppConfig.serverHost,
              onTap: () async {
                await showServerAddressDialog(context);
                if (mounted) setState(() {});
              },
            ),
            _Tile(
              icon: Icons.system_update_outlined,
              title: '检查更新',
              subtitle: '查看新版本并在线升级',
              onTap: () => _checkUpdate(context),
            ),
          ]),

          // ── 通知 ──
          const _SectionLabel('通知'),
          _GroupCard(children: [
            _Tile(
              icon: Icons.notifications_outlined,
              title: '通知中心',
              subtitle: '超支提醒、家庭成员记账、家庭申请等',
              badge: unreadCount,
              onTap: () async {
                await Navigator.push(
                    context, glassRoute(const NotificationsPage()));
                if (mounted) notify.loadUnreadCount();
              },
            ),
            _Tile(
              icon: Icons.tune_outlined,
              title: '通知设置',
              subtitle: '按类型开关通知、编辑通知文案格式',
              onTap: () => Navigator.push(
                  context, glassRoute(const NotificationSettingsPage())),
            ),
          ]),

          // ── 家庭与成员 ──
          const _SectionLabel('家庭与成员'),
          _GroupCard(children: [
            _Tile(
              icon: Icons.family_restroom_outlined,
              title: '家庭管理',
              subtitle: '创建 / 加入家庭、家庭码、入伙审批',
              onTap: () => context.push('/family'),
            ),
            _Tile(
              icon: Icons.people_outline,
              title: '用户管理',
              subtitle: '查看家庭成员、调整管理员、移除成员',
              onTap: () => Navigator.push(
                  context, glassRoute(const UserManagementPage())),
            ),
          ]),

          // ── 财务 ──
          const _SectionLabel('财务'),
          _GroupCard(children: [
            _Tile(
              icon: Icons.assignment_outlined,
              title: '财务预规划',
              subtitle: '收入分配比例、储蓄目标、投资参数',
              onTap: () => context.push('/plan'),
            ),
          ]),

          // ── 安全 ──
          const _SectionLabel('安全'),
          _GroupCard(children: [
            _Tile(
              icon: Icons.security_outlined,
              title: '账号安全',
              subtitle: '修改密码、编辑资料等',
              onTap: () => context.push('/security'),
            ),
            Consumer<DeviceAuthService>(
              builder: (ctx, deviceAuth, _) => _Tile(
                icon: Icons.fingerprint,
                title: '生物识别登录',
                subtitle: deviceAuth.getStatusDescription(),
                trailing: kIsWeb || !deviceAuth.isSupported
                    ? null
                    : Switch(
                        value: deviceAuth.isEnabled,
                        onChanged: (v) => deviceAuth.setEnabled(v),
                      ),
              ),
            ),
          ]),

          // ── 账号 ──
          const _SectionLabel('账号'),
          _GroupCard(children: [
            _Tile(
              icon: Icons.switch_account_outlined,
              title: '切换账号',
              subtitle: '保留已记住的账号，回到登录页选择其他账号',
              onTap: () => _confirmSwitchAccount(context),
            ),
            _Tile(
              icon: Icons.logout,
              title: '退出登录',
              subtitle: '清除本机凭据，需重新输入密码',
              danger: true,
              onTap: () => _confirmLogout(context),
            ),
          ]),
        ],
      ),
    );
  }

  /// 检查更新（Web 刷新 / 移动端在线升级）
  ///
  /// 无论有没有新版本，都展示「当前版本 / 最新版本」两个正式版本号
  /// （如 v1.2.0）。构建号（+2084 这类）只用于内部比较，不展示给用户。
  Future<void> _checkUpdate(BuildContext context) async {
    if (kIsWeb) {
      final info = await WebUpdater.instance.check(force: true);
      if (!context.mounted) return;
      final current = AppConfig.appVersion;
      final latest = info?.version ?? current;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('检查更新'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              VersionLine(label: '当前版本', version: 'v$current'),
              const SizedBox(height: 6),
              VersionLine(label: '最新版本', version: 'v$latest'),
              const SizedBox(height: 14),
              Text(info == null
                  ? '当前已是最新版本'
                  : (info.notes.isEmpty
                      ? '发现新版本 v${info.version}，点击立即刷新即可加载最新界面。'
                      : info.notes)),
            ],
          ),
          actions: [
            if (info == null)
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('知道了'),
              )
            else ...[
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('稍后')),
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  WebUpdater.instance.applyUpdate();
                },
                child: const Text('立即刷新'),
              ),
            ],
          ],
        ),
      );
      return;
    }

    final res = await UpdaterService.checkDetailed();
    if (!context.mounted) return;
    if (res.info != null) {
      await UpdaterService.showUpdateDialog(context, res.info!,
          currentVersion: res.currentVersion);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('检查更新'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VersionLine(label: '当前版本', version: 'v${res.currentVersion}'),
            const SizedBox(height: 6),
            VersionLine(
              label: '最新版本',
              version: res.ok
                  ? 'v${res.latestVersion ?? res.currentVersion}'
                  : '获取失败',
            ),
            const SizedBox(height: 14),
            Text(res.ok ? '当前已是最新版本' : '检查更新失败，请检查网络后重试'),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}

/// 组标题：小号弱化文字，位于卡片组上方（参考图「唤醒设置」样式）。
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 0, 8),
      child: Text(
        text.toUpperCase(),
        style: Design.label(context),
      ),
    );
  }
}

/// 分组卡片：圆角容器，行间细分隔线（左缩进对齐文字）。
class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(Padding(
          padding: const EdgeInsets.only(left: 60),
          child: Divider(height: 1, color: Design.hairline(context)),
        ));
      }
      rows.add(children[i]);
    }
    // 烟色玻璃分组卡（半透渐变 + 1px 高光描边）
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: Column(children: rows),
    );
  }
}

/// 单行设置项：图标 | 标题+副标题 | 尾部（值/开关/箭头）。
class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.badge = 0,
    this.trailing,
    this.danger = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final int badge;
  final Widget? trailing;
  final bool danger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final titleColor = danger ? Theme.of(context).colorScheme.error : null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon,
                size: 22,
                color: danger
                    ? Theme.of(context).colorScheme.error
                    : AppTheme.textDim),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: titleColor),
                      ),
                    ),
                    if (badge > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.error,
                            borderRadius: BorderRadius.circular(10)),
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ]),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: AppTheme.textDim),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ] else if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 20, color: AppTheme.textDim),
            ],
          ],
        ),
      ),
    );
  }
}

/// 外观（主题三档：跟随系统 / 浅色 / 深色），点击切换。
class _ThemeTile extends StatelessWidget {
  const _ThemeTile({required this.theme});
  final ThemeController theme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.palette_outlined, size: 22, color: AppTheme.textDim),
            const SizedBox(width: 12),
            Text('外观',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final m in AppThemeMode.values)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: _ThemeOption(
                        mode: m,
                        selected: theme.mode == m,
                        onTap: () => theme.setMode(m)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption(
      {required this.mode, required this.selected, required this.onTap});
  final AppThemeMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : AppTheme.glassSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? scheme.primary : AppTheme.cardBorder,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(children: [
          Icon(mode.icon,
              size: 20, color: selected ? scheme.primary : AppTheme.textDim),
          const SizedBox(height: 4),
          Text(
            mode.label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? scheme.primary : AppTheme.textDim,
            ),
          ),
        ]),
      ),
    );
  }
}

/// 通知中心页面
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  List<NotificationItem> _list = [];
  int _unreadCount = 0;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  final Set<int> _pendingRead = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ApiClient.instance.listNotifications(page: 1, size: 100);
      if (!mounted) return;
      if (r.ok && r.data != null) {
        final raw = r.data!['list'] as List? ?? [];
        setState(() {
          _list = raw
              .map((e) => NotificationItem.fromJson(e as Map<String, dynamic>))
              .toList();
          _unreadCount = (r.data!['unreadCount'] as num? ?? 0).toInt();
          _loading = false;
        });
      } else {
        setState(() {
          _error = r.message.isNotEmpty ? r.message : '加载失败';
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '网络错误：$e';
        _loading = false;
      });
    }
  }

  Future<void> _markRead(NotificationItem n) async {
    if (n.read || _pendingRead.contains(n.id)) return;
    setState(() => _pendingRead.add(n.id));
    try {
      final r = await ApiClient.instance.markNotificationRead(n.id);
      if (!mounted) return;
      setState(() {
        _pendingRead.remove(n.id);
        if (r.ok) {
          final idx = _list.indexWhere((e) => e.id == n.id);
          if (idx >= 0) {
            final updated = NotificationItem(
              id: n.id,
              uid: n.uid,
              type: n.type,
              title: n.title,
              content: n.content,
              data: n.data,
              read: true,
              createdAt: n.createdAt,
            );
            _list[idx] = updated;
            if (_unreadCount > 0) _unreadCount--;
          }
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _pendingRead.remove(n.id));
    }
  }

  Future<void> _markAllRead() async {
    if (_busy || _unreadCount == 0) return;
    setState(() => _busy = true);
    try {
      final r = await ApiClient.instance.markAllNotificationsRead();
      if (!mounted) return;
      if (r.ok) {
        setState(() {
          _list = _list
              .map((n) => NotificationItem(
                    id: n.id,
                    uid: n.uid,
                    type: n.type,
                    title: n.title,
                    content: n.content,
                    data: n.data,
                    read: true,
                    createdAt: n.createdAt,
                  ))
              .toList();
          _unreadCount = 0;
        });
      }
    } catch (_) {}
    setState(() => _busy = false);
  }

  IconData _iconOf(String t) {
    switch (t) {
      case NotifyType.overSpend:
        return Icons.warning_amber_rounded;
      case NotifyType.bigPurchase:
        return Icons.shopping_bag_outlined;
      case NotifyType.familyApply:
        return Icons.family_restroom;
      case NotifyType.familyResult:
        return Icons.verified_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  Color _colorOf(String t) {
    // 统一到设计系统语义色，不用 Material 原色
    switch (t) {
      case NotifyType.overSpend:
        return Design.gain; // 红：超支警示
      case NotifyType.bigPurchase:
        return Design.gold; // 金：大额消费
      case NotifyType.familyApply:
        return Design.blue; // 蓝：家庭申请
      case NotifyType.familyResult:
        return Design.loss; // 绿：结果
      default:
        return Design.slate;
    }
  }

  String _timeStr(int unix) {
    if (unix == 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays < 7) return '${diff.inDays} 天前';
    return '${dt.month}-${dt.day}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GlassAppBar(
        title: const Text('通知中心'),
        actions: [
          if (_unreadCount > 0)
            TextButton.icon(
              onPressed: _busy ? null : _markAllRead,
              icon: const Icon(Icons.done_all, size: 18),
              label: const Text('全部已读'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.cloud_off, size: 48, color: AppTheme.line),
                      const SizedBox(height: 8),
                      Text(_error!,
                          style:
                              TextStyle(color: AppTheme.textDim, fontSize: 13)),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                )
              : _list.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.notifications_off_outlined,
                              size: 64, color: AppTheme.line),
                          SizedBox(height: 8),
                          Text('暂无通知',
                              style: TextStyle(color: AppTheme.textDim)),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        itemCount: _list.length,
                        itemBuilder: (_, i) => _noticeCard(_list[i]),
                      ),
                    ),
    );
  }

  Widget _noticeCard(NotificationItem n) {
    final color = _colorOf(n.type);
    final isPending = _pendingRead.contains(n.id);
    final unread = !n.read;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Design.panel(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Design.hairline(context), width: 0.6),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: unread ? () => _markRead(n) : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(_iconOf(n.type), color: color, size: 19),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              n.title.isEmpty
                                  ? NotifyType.labelOf(n.type)
                                  : n.title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight:
                                    unread ? FontWeight.w700 : FontWeight.w500,
                                color: Design.primaryText(context),
                              ),
                            ),
                          ),
                          if (unread)
                            Container(
                              width: 8,
                              height: 8,
                              margin: const EdgeInsets.only(left: 6),
                              decoration: BoxDecoration(
                                  color: Design.gain, shape: BoxShape.circle),
                            ),
                        ],
                      ),
                      if (n.content.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          n.content,
                          style: Design.caption(context)
                              .copyWith(fontSize: 13, height: 1.4),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              NotifyType.labelOf(n.type),
                              style: TextStyle(fontSize: 10.5, color: color),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_timeStr(n.createdAt),
                              style: Design.caption(context)
                                  .copyWith(fontSize: 11.5)),
                          const Spacer(),
                          if (unread)
                            isPending
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : Icon(Icons.chevron_right,
                                    size: 18,
                                    color: Design.secondaryText(context)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 用户管理（家庭成员）页
class UserManagementPage extends StatefulWidget {
  const UserManagementPage({super.key, this.initialMembers});

  /// 仅供 widget 测试注入成员，生产路径恒为 null（走 /api/family/members）。
  /// 注入时不再发网络请求，便于确定性地验证昵称显示口径。
  final List<FamilyMember>? initialMembers;

  @override
  State<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends State<UserManagementPage> {
  List<FamilyMember> _members = [];
  bool _loading = true;
  bool _hasFamily = false;
  bool _isAdmin = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final injected = widget.initialMembers;
    if (injected != null) {
      // 测试注入：跳过网络，直接渲染给定成员（昵称显示口径的确定性用例）。
      _members = injected;
      _hasFamily = true;
      _isAdmin = false;
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    final fam = await ApiClient.instance.getFamily();
    if (!mounted) return;
    if (!fam.ok || fam.data == null || fam.data!['family'] == null) {
      setState(() {
        _hasFamily = false;
        _loading = false;
      });
      return;
    }
    _hasFamily = true;
    final m = await ApiClient.instance.familyMembers();
    if (!mounted) return;
    final me = context.read<AuthState>().user;
    if (m.ok && m.data != null) {
      _members = m.data!;
      _isAdmin = _members.any((mm) => mm.userId == me?.id && mm.isAdmin);
    }
    setState(() => _loading = false);
  }

  /// 家庭成员列表统一显示口径：昵称优先，重名补用户名（R-10 ⑤⑥）。
  String _labelOf(FamilyMember m) {
    final duplicates = duplicatedNicknames(_members.map((e) => e.nickname));
    return memberLabel(m.nickname, m.username,
        duplicated: duplicates.contains(m.nickname.trim()));
  }

  Future<void> _editNotifySettings(FamilyMember m) async {
    await Navigator.push(
      context,
      glassRoute(NotificationSettingsPage(member: m)),
    );
  }

  Future<void> _toggleAdmin(FamilyMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(m.isAdmin ? '取消该成员的管理员权限？' : '将该成员设为管理员？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认')),
        ],
      ),
    );
    if (ok != true) return;
    final r = await ApiClient.instance.updateFamilyMember(m.id, !m.isAdmin);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.ok ? '已更新' : (r.message.isEmpty ? '失败' : r.message))));
    _load();
  }

  Future<void> _removeMember(FamilyMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text('确认移除 ${_labelOf(m)}？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final r = await ApiClient.instance.removeFamilyMember(m.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.ok ? '已移除' : (r.message.isEmpty ? '失败' : r.message)),
        duration: const Duration(milliseconds: 1100)));
    _load();
  }

  Future<void> _forceDeleteFamily() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('立即执行家庭删除'),
        content: const Text('冷静期已到期？点击确认将立即解散家庭并清除所有成员关系。\n此操作不可撤销。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('立即删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final r = await ApiClient.instance.forceDeleteFamily();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.ok ? '家庭已删除' : (r.message.isEmpty ? '失败' : r.message)),
        duration: const Duration(milliseconds: 1100)));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GlassAppBar(title: const Text('用户管理')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !_hasFamily
              ? const Center(child: Text('未加入家庭'))
              : ListView(
                  children: [
                    if (_isAdmin)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Design.panelAlt(context),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: Design.hairline(context), width: 0.6),
                          ),
                          child: Row(children: [
                            Icon(Icons.admin_panel_settings_outlined,
                                color: Design.wealth(context), size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text('你是家庭管理员，可管理成员角色与执行冷静期到期后的家庭删除',
                                    style: Design.caption(context)
                                        .copyWith(fontSize: 13))),
                            const SizedBox(width: 6),
                            FilledButton.tonal(
                              onPressed: _forceDeleteFamily,
                              child: const Text('执行删除'),
                            ),
                          ]),
                        ),
                      ),
                    ..._members.map((m) {
                      final isMe =
                          m.userId == context.read<AuthState>().user?.id;
                      // 昵称优先 / 重名补用户名；存量超长昵称单行省略，不截断。
                      final label = _labelOf(m) + (isMe ? '（我）' : '');
                      return ListTile(
                        leading: AccountAvatar(
                          avatar: m.avatar,
                          nickname: m.nickname,
                          username: m.username,
                          size: 40,
                        ),
                        title: Text(label,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(m.isAdmin ? '家庭管理员' : '成员'),
                        trailing: _isAdmin && !isMe
                            ? PopupMenuButton<String>(
                                onSelected: (v) {
                                  if (v == 'notify') _editNotifySettings(m);
                                  if (v == 'admin') _toggleAdmin(m);
                                  if (v == 'remove') _removeMember(m);
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                      value: 'notify', child: Text('通知设置')),
                                  PopupMenuItem(
                                      value: 'admin',
                                      child:
                                          Text(m.isAdmin ? '取消管理员' : '设为管理员')),
                                  const PopupMenuItem(
                                      value: 'remove', child: Text('移除出家庭')),
                                ],
                              )
                            : (m.isAdmin
                                ? Icon(Icons.star,
                                    color: Design.wealth(context))
                                : null),
                      );
                    }),
                  ],
                ),
    );
  }
}

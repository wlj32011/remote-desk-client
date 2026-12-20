// 比邻远程：桌面版主页（11-23 用户选定 Codex 设计稿“方案 A 明亮简约”）
// 左侧导航：品牌名、远程协助、设备列表，底部设置；
// 「远程协助」：左卡片“允许控制本机”（识别码 + 临时密码），右卡片“控制远程设备”（输入识别码 + 两个按钮），
// 下面一排“最近连接”设备卡片；底部状态栏。只用公开 API（gFFI / bind / connect），不改 RustDesk 的连接逻辑。
import 'dart:async';
import 'package:window_manager/window_manager.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/bilin_links.dart';
import 'package:flutter_hbb/desktop/pages/connection_page.dart'
    show OnlineStatusWidget;
import 'package:flutter_hbb/desktop/pages/bilin_pages.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:http/http.dart' as http;
import 'package:get/get.dart';
import 'package:provider/provider.dart';

class BilinColors {
  static const brand = Color(0xFF1E66FF);
  static const teal = Color(0xFF1ED6B5);
  static const online = Color(0xFF22C55E);
  static bool isDark(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark;
  static Color page(BuildContext c) =>
      isDark(c) ? const Color(0xFF1B1D22) : const Color(0xFFF5F7FB);
  static Color sidebar(BuildContext c) =>
      isDark(c) ? const Color(0xFF16181C) : const Color(0xFFF0F3F9);
  static Color card(BuildContext c) =>
      isDark(c) ? const Color(0xFF24272E) : Colors.white;
  static Color field(BuildContext c) =>
      isDark(c) ? const Color(0xFF2A3346) : const Color(0xFFEDF3FE);
  static Color border(BuildContext c) =>
      isDark(c) ? const Color(0xFF33373F) : const Color(0xFFE3E8F0);
  static Color inputBorder(BuildContext c) =>
      isDark(c) ? const Color(0xFF3B4150) : const Color(0xFFCFD6E2);
  static Color text(BuildContext c) =>
      isDark(c) ? const Color(0xFFF2F3F5) : const Color(0xFF111827);
  static Color sub(BuildContext c) =>
      isDark(c) ? const Color(0xFF9AA0AA) : const Color(0xFF6B7280);
}

/// 标题前的品牌色小竖条
Widget bilinTitle(BuildContext context, String text, {double size = 20}) {
  return Row(
    children: [
      Container(
        width: 4,
        height: size * 1.05,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(2),
          gradient: const LinearGradient(
            colors: [BilinColors.brand, BilinColors.teal],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
      ),
      const SizedBox(width: 10),
      Text(text,
          style: TextStyle(
              fontSize: size,
              fontWeight: FontWeight.w700,
              color: BilinColors.text(context))),
    ],
  );
}

/// 当前页：0 远程协助，1 设备列表，2 设置
final RxInt bilinNav = 0.obs;

/// 主页整体：左导航 + 内容区。[notice] 是 RustDesk 原有的安装/权限/更新提示卡片，原样放在内容区顶部。
class BilinHome extends StatefulWidget {
  final Widget? notice;
  const BilinHome({Key? key, this.notice}) : super(key: key);

  @override
  State<BilinHome> createState() => _BilinHomeState();
}

class _BilinHomeState extends State<BilinHome> {
  Timer? _syncTimer;
  Timer? _incomingTimer;
  int _incoming = 0;

  @override
  void dispose() {
    _syncTimer?.cancel();
    _incomingTimer?.cancel();
    super.dispose();
  }

  // 本机从“没人连”变成“有人在远程”时，把主界面收到托盘（右下角图标还能再打开）
  Future<void> _checkIncoming() async {
    int n = 0;
    try {
      n = int.tryParse(await bind.mainGetCommon(key: 'bilin-controlled-count')) ?? 0;
    } catch (_) {}
    if (n > 0 && _incoming == 0) {
      try {
        if (await windowManager.isVisible()) await windowManager.hide();
      } catch (_) {}
    }
    _incoming = n;
  }

  @override
  void initState() {
    super.initState();
    bilinLoadMode();
    // 安装时没勾“开机自动启动”的，装好后第一次打开时关掉
    if (isWindows && bind.mainIsInstalled()) {
      final v = bind.mainGetLocalOption(key: 'bilin-autostart-after-install');
      if (v.isNotEmpty) {
        bind.mainSetLocalOption(key: 'bilin-autostart-after-install', value: '');
        if (v == 'N') start_service(false);
      }
    }
    // 托盘点过“退出”的，再打开时恢复被控
    bind.mainGetOptions().then((s) {
      try {
        final m = Map<String, dynamic>.from(jsonDecode(s));
        if (m['bilin-quit'] == 'Y') {
          m.remove('bilin-quit');
          m.remove('stop-service');
          bind.mainSetOptions(json: jsonEncode(m));
        }
      } catch (_) {}
    });
    if (isWindows || isLinux || isMacOS) {
      _incomingTimer =
          Timer.periodic(const Duration(seconds: 2), (_) => _checkIncoming());
    }
    // 本机登记进账号（带免密哈希），同账号的电脑就能免密连本机。启动后和每次登录后都做
    Future.delayed(const Duration(seconds: 3), bilinSyncAccountDevices);
    // 开着的时候每 3 分钟核对一次：免密哈希没登记上（刚装好服务还没起来等）就补上
    _syncTimer = Timer.periodic(
        const Duration(minutes: 3), (_) => bilinSyncAccountDevices());
    ever(gFFI.userModel.userName, (String name) {
      if (name.isNotEmpty) bilinSyncAccountDevices();
    });
    // 仅被控模式下回到“远程协助”页
    ever(bilinMode, (_) {
      if (bilinMode.value == 'incoming' && bilinNav.value == 1) {
        bilinNav.value = 0;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: BilinColors.page(context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSidebar(context),
          Expanded(
            child: Column(
              children: [
                Expanded(
                  child: Obx(() => IndexedStack(
                        index: bilinNav.value,
                        children: [
                          _AssistPage(
                              notice: widget.notice,
                              onShowAll: () => bilinNav.value = 1),
                          const BilinDevicesPage(),
                          BilinSettingsPage(onBack: () => bilinNav.value = 0),
                        ],
                      )),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: BilinColors.card(context),
                    border: Border(
                        top: BorderSide(color: BilinColors.border(context))),
                  ),
                  child: OnlineStatusWidget(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(BuildContext context) {
    return Container(
      width: 188,
      color: BilinColors.sidebar(context),
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset('assets/icon.png', width: 30, height: 30),
              ),
              const SizedBox(width: 10),
              Text('比邻远程',
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: BilinColors.text(context))),
            ],
          ).paddingOnly(left: 6, bottom: 22),
          _navItem(context, 0, Icons.desktop_windows_outlined, '远程协助'),
          const SizedBox(height: 6),
          Obx(() => bilinMode.value == 'incoming'
              ? const SizedBox()
              : _navItem(context, 1, Icons.devices_outlined, '设备列表')),
          const Spacer(),
          const _AccountButton(),
          const SizedBox(height: 4),
          _navItem(context, 2, Icons.settings_outlined, '设置'),
        ],
      ),
    );
  }

  Widget _navItem(BuildContext context, int index, IconData icon, String label) {
    return Obx(() => _sideButton(context, icon, label, () => bilinNav.value = index,
        selected: bilinNav.value == index));
  }

  Widget _sideButton(
      BuildContext context, IconData icon, String label, VoidCallback onTap,
      {bool selected = false}) {
    final color = selected ? BilinColors.brand : BilinColors.text(context);
    return Material(
      color: selected
          ? BilinColors.brand
              .withOpacity(BilinColors.isDark(context) ? 0.22 : 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Row(
            children: [
              const SizedBox(width: 14),
              Icon(icon, color: color, size: 21),
              const SizedBox(width: 12),
              Text(label,
                  style: TextStyle(
                      fontSize: 15,
                      color: color,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.normal)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 白色圆角卡片
class BilinCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const BilinCard(
      {required this.child,
      this.padding = const EdgeInsets.fromLTRB(24, 22, 24, 24)});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: BilinColors.card(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BilinColors.border(context)),
        boxShadow: BilinColors.isDark(context)
            ? null
            : [
                BoxShadow(
                    color: const Color(0xFF1F2937).withOpacity(0.04),
                    blurRadius: 16,
                    offset: const Offset(0, 4)),
              ],
      ),
      child: child,
    );
  }
}

/// 「远程协助」页
class _AssistPage extends StatelessWidget {
  final Widget? notice;
  final VoidCallback onShowAll;
  const _AssistPage({this.notice, required this.onShowAll});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null) notice!,
          Obx(() => bilinMode.value == 'incoming'
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _LocalCard(),
                        const SizedBox(height: 14),
                        Text('当前为“仅被控”模式：本机只允许被远程控制。可在左下角账号菜单里切换。',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 13, color: BilinColors.sub(context))),
                      ],
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 窗口窄（每张卡不到约 340 宽）时两张卡上下排，避免字被截掉
                    LayoutBuilder(builder: (context, c) {
                      if (c.maxWidth < 700) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: const [
                            _LocalCard(),
                            SizedBox(height: 16),
                            IntrinsicHeight(child: _RemoteCard()),
                          ],
                        );
                      }
                      return const IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _LocalCard()),
                            SizedBox(width: 18),
                            Expanded(child: _RemoteCard()),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 24),
                    _RecentRow(onShowAll: onShowAll),
                  ],
                )),
        ],
      ),
    );
  }
}

/// 左卡片：允许控制本机
class _LocalCard extends StatelessWidget {
  const _LocalCard();

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(builder: (context, model, _) {
        final showOneTime = model.approveMode != 'click' &&
            model.verificationMethod != kUsePermanentPassword;
        return BilinCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              bilinTitle(context, '允许控制本机'),
              const SizedBox(height: 18),
              _InfoField(
                label: '本机识别码',
                listenable: model.serverId,
                value: () => groupId(model.serverId.text),
                copyText: () => model.serverId.text,
                big: true,
              ),
              const SizedBox(height: 12),
              _PasswordField(model: model, showOneTime: showOneTime),
            ],
          ),
        );
      }),
    );
  }
}

/// 识别码三位一组：218181697 -> 218 181 697
String groupId(String id) {
  final s = id.replaceAll(' ', '');
  if (s.isEmpty) return '…';
  if (int.tryParse(s) == null) return s;
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(' ');
    buf.write(s[i]);
  }
  return buf.toString();
}

class _IconBtn extends StatelessWidget {
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  const _IconBtn(this.icon, this.tip, this.onTap);

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 21, color: BilinColors.sub(context)),
        ),
      ),
    );
  }
}

Widget _fieldBox(BuildContext context, {required Widget child}) {
  return Container(
    padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
    decoration: BoxDecoration(
      color: BilinColors.field(context),
      borderRadius: BorderRadius.circular(12),
    ),
    child: child,
  );
}

class _InfoField extends StatelessWidget {
  final String label;
  final Listenable listenable;
  final String Function() value;
  final String Function() copyText;
  final bool big;
  const _InfoField(
      {required this.label,
      required this.listenable,
      required this.value,
      required this.copyText,
      this.big = false});

  @override
  Widget build(BuildContext context) {
    return _fieldBox(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(fontSize: 13, color: BilinColors.sub(context))),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: AnimatedBuilder(
                  animation: listenable,
                  builder: (context, _) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value(),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: big ? 32 : 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
                        color: BilinColors.text(context),
                      ),
                    ),
                  ),
                ),
              ),
              _IconBtn(Icons.copy_rounded, '复制', () {
                Clipboard.setData(ClipboardData(text: copyText()));
                showToast(translate('Copied'));
              }),
            ],
          ),
        ],
      ),
    );
  }
}

class _PasswordField extends StatefulWidget {
  final ServerModel model;
  final bool showOneTime;
  const _PasswordField({required this.model, required this.showOneTime});

  @override
  State<_PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<_PasswordField> {
  bool _visible = true;

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return _fieldBox(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.showOneTime ? '临时密码' : '访问密码',
              style: TextStyle(fontSize: 13, color: BilinColors.sub(context))),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: AnimatedBuilder(
                  animation: model.serverPasswd,
                  builder: (context, _) {
                    final pwd = model.serverPasswd.text;
                    final shown = widget.showOneTime
                        ? (_visible ? pwd : '••••••')
                        : '已设置固定密码';
                    return FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        shown.isEmpty ? '-' : shown,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: widget.showOneTime ? 28 : 15,
                          fontWeight: widget.showOneTime
                              ? FontWeight.w800
                              : FontWeight.normal,
                          letterSpacing: widget.showOneTime ? 1.2 : 0,
                          color: BilinColors.text(context),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (widget.showOneTime) ...[
                _IconBtn(
                    _visible
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    _visible ? '隐藏' : '显示',
                    () => setState(() => _visible = !_visible)),
                _IconBtn(Icons.sync_rounded, '换一个密码',
                    () => bind.mainUpdateTemporaryPassword()),
                _IconBtn(Icons.copy_rounded, '复制', () {
                  Clipboard.setData(
                      ClipboardData(text: model.serverPasswd.text));
                  showToast(translate('Copied'));
                }),
              ],
              if (!widget.showOneTime && !bind.isDisableSettings())
                _IconBtn(Icons.edit_outlined, '修改密码', () {
                  bilinSettingsSection.value = 'safety';
                  bilinNav.value = 2;
                }),
            ],
          ),
        ],
      ),
    );
  }
}

/// 右卡片：控制远程设备
class _RemoteCard extends StatefulWidget {
  const _RemoteCard();

  @override
  State<_RemoteCard> createState() => _RemoteCardState();
}

class _RemoteCardState extends State<_RemoteCard> {
  final _idCtrl = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _idCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  String get _id => _idCtrl.text.replaceAll(' ', '');

  void _go({bool file = false}) {
    if (_id.isEmpty) {
      _focus.requestFocus();
      showToast('请先输入对方的识别码');
      return;
    }
    if (file) {
      connect(context, _id, isFileTransfer: true);
    } else {
      bilinConnect(context, _id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return BilinCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bilinTitle(context, '控制远程设备'),
          const SizedBox(height: 14),
          const Spacer(),
          TextField(
            controller: _idCtrl,
            focusNode: _focus,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [IDTextInputFormatter()],
            onSubmitted: (_) => _go(),
            style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.0,
                color: BilinColors.text(context)),
            decoration: InputDecoration(
              hintText: '输入对方识别码',
              hintStyle: TextStyle(
                  fontSize: 17,
                  letterSpacing: 0,
                  fontWeight: FontWeight.normal,
                  color: BilinColors.sub(context)),
              filled: true,
              fillColor: BilinColors.card(context),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
              border: OutlineInputBorder(
                  borderRadius: radius,
                  borderSide:
                      BorderSide(color: BilinColors.inputBorder(context))),
              enabledBorder: OutlineInputBorder(
                  borderRadius: radius,
                  borderSide: BorderSide(
                      color: BilinColors.inputBorder(context), width: 1.2)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: radius,
                  borderSide:
                      const BorderSide(color: BilinColors.brand, width: 1.6)),
            ),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    onPressed: () => _go(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: BilinColors.brand,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: radius),
                    ),
                    child: const Text('远程控制',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(Icons.content_paste_rounded,
                  size: 15, color: BilinColors.sub(context)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text('传文件：在本机复制文件，到远程画面里粘贴即可',
                  style:
                      TextStyle(fontSize: 13, color: BilinColors.sub(context))),
            ),
          ]),
          const Spacer(),
        ],
      ),
    );
  }
}

/// 最近连接：一排设备卡片（最多 4 台），点卡片直接连
class _RecentRow extends StatefulWidget {
  final VoidCallback onShowAll;
  const _RecentRow({required this.onShowAll});

  @override
  State<_RecentRow> createState() => _RecentRowState();
}

class _RecentRowState extends State<_RecentRow> {
  @override
  void initState() {
    super.initState();
    bind.mainLoadRecentPeers();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: gFFI.recentPeersModel,
      child: Consumer<Peers>(builder: (context, model, _) {
        final peers = model.peers.take(4).toList();
        if (peers.isNotEmpty && model.event == UpdateEvent.load) {
          bind.queryOnlines(ids: peers.map((p) => p.id).toList());
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                bilinTitle(context, '最近连接', size: 19),
                const Spacer(),
                TextButton(
                  onPressed: widget.onShowAll,
                  child: const Text('查看全部',
                      style: TextStyle(color: BilinColors.brand)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (peers.isEmpty)
              BilinCard(
                padding: const EdgeInsets.symmetric(vertical: 34),
                child: Center(
                  child: Text('还没有连接过的设备，输入对方识别码开始第一次远程吧',
                      style: TextStyle(
                          fontSize: 14, color: BilinColors.sub(context))),
                ),
              )
            else
              LayoutBuilder(builder: (context, c) {
                final cols = ((c.maxWidth + 14) ~/ (210 + 14)).clamp(1, 4);
                final shown = peers.take(cols).toList();
                return Row(
                  children: [
                    for (var i = 0; i < cols; i++) ...[
                      if (i > 0) const SizedBox(width: 14),
                      Expanded(
                          child: i < shown.length
                              ? _PeerCard(peer: shown[i])
                              : const SizedBox()),
                    ],
                  ],
                );
              }),
          ],
        );
      }),
    );
  }
}

class _PeerCard extends StatelessWidget {
  final Peer peer;
  const _PeerCard({required this.peer});

  String get _name {
    // 优先用账号设备列表里的备注
    final ab = bilinAb()?.peers.firstWhereOrNull((e) => e.id == peer.id);
    if (ab != null && ab.alias.isNotEmpty) return ab.alias;
    if (peer.alias.isNotEmpty) return peer.alias;
    if (peer.hostname.isNotEmpty) return peer.hostname;
    return groupId(peer.id);
  }

  IconData get _icon {
    final p = peer.platform.toLowerCase();
    if (p.contains('android') || p.contains('ios')) {
      return Icons.smartphone_outlined;
    }
    if (p.contains('mac')) return Icons.laptop_mac_outlined;
    return Icons.desktop_windows_outlined;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => bilinConnect(context, peer.id),
        child: BilinCard(
          padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
          child: Row(
            children: [
              Icon(_icon, size: 44, color: BilinColors.sub(context)),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 账号设备列表拉下来后自动换成备注名
                    Obx(() => Text(_name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: BilinColors.text(context)))),
                    const SizedBox(height: 4),
                    Text(groupId(peer.id),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14, color: BilinColors.sub(context))),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: peer.online
                                ? BilinColors.online
                                : const Color(0xFFB8BEC8),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(peer.online ? '在线' : '离线',
                            style: TextStyle(
                                fontSize: 13,
                                color: BilinColors.sub(context))),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ===== 账号：登录 / 注册 / 模式 =====

/// 'both' = 主控 + 被控；'incoming' = 仅被控
final RxString bilinMode = 'both'.obs;
const _kBilinModeKey = 'bilin-mode';

void bilinLoadMode() {
  final v = bind.mainGetLocalOption(key: _kBilinModeKey);
  bilinMode.value = v == 'incoming' ? 'incoming' : 'both';
}

Future<void> bilinSetMode(String mode) async {
  bilinMode.value = mode;
  await bind.mainSetLocalOption(key: _kBilinModeKey, value: mode);
}

String bilinModeLabel(String mode) => mode == 'incoming' ? '仅被控' : '主控 + 被控';

/// 侧栏底部的账号入口
class _AccountButton extends StatelessWidget {
  const _AccountButton();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final name = gFFI.userModel.userName.value;
      if (name.isEmpty) {
        return Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => showBilinLoginDialog(context),
            child: SizedBox(
              height: 46,
              child: Row(children: [
                const SizedBox(width: 14),
                Icon(Icons.account_circle_outlined,
                    size: 21, color: BilinColors.text(context)),
                const SizedBox(width: 12),
                Text('登录 / 注册',
                    style: TextStyle(
                        fontSize: 15, color: BilinColors.text(context))),
              ]),
            ),
          ),
        );
      }
      return PopupMenuButton<String>(
        tooltip: '账号',
        offset: const Offset(0, -110),
        onSelected: (v) async {
          if (v == 'mode') {
            await bilinSetMode(
                bilinMode.value == 'incoming' ? 'both' : 'incoming');
            showToast('已切换为“${bilinModeLabel(bilinMode.value)}”');
          } else if (v == 'logout') {
            await gFFI.userModel.logOut();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
              value: 'mode',
              child: Text(bilinMode.value == 'incoming'
                  ? '切换为“主控 + 被控”'
                  : '切换为“仅被控”')),
          const PopupMenuItem(value: 'logout', child: Text('退出登录')),
        ],
        child: Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: BilinColors.brand,
              child: Text(name.characters.first.toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: BilinColors.text(context))),
                  Text(bilinModeLabel(bilinMode.value),
                      style: TextStyle(
                          fontSize: 12, color: BilinColors.sub(context))),
                ],
              ),
            ),
          ]),
        ),
      );
    });
  }
}

Future<void> showBilinLoginDialog(BuildContext context) async {
  await showDialog(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _LoginDialog(),
  );
}

class _LoginDialog extends StatefulWidget {
  const _LoginDialog();

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

/// 比邻：手机号账号。登录默认用密码，也可以切到验证码登录；注册要验证码并设置密码；
/// 忘记密码用验证码重设。后台接口在 /api/bilin/*（返回格式同 /api/login）。
enum _BilinAuthPage { login, register, reset }

const kBilinLastPhone = 'bilin-last-phone';

class _LoginDialogState extends State<_LoginDialog> {
  _BilinAuthPage _page = _BilinAuthPage.login;
  bool _bySms = false;
  bool _busy = false;
  bool _sending = false;
  bool _showPwd = false;
  int _countdown = 0;
  Timer? _timer;
  String _error = '';
  String _mode = bilinMode.value;
  final _phone = TextEditingController();
  final _pwd = TextEditingController();
  final _pwd2 = TextEditingController();
  final _code = TextEditingController();

  @override
  void initState() {
    super.initState();
    _phone.text = bind.mainGetLocalOption(key: kBilinLastPhone);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _pwd.dispose();
    _pwd2.dispose();
    _code.dispose();
    super.dispose();
  }

  // A dismissed route may remain mounted during its exit animation.
  bool get _active => mounted && ModalRoute.of(context)?.isActive == true;

  bool get _needCode => _page != _BilinAuthPage.login || _bySms;
  bool get _needPwd => _page != _BilinAuthPage.login || !_bySms;
  bool get _needPwd2 => _page != _BilinAuthPage.login;

  String get _purpose => switch (_page) {
        _BilinAuthPage.register => 'register',
        _BilinAuthPage.reset => 'reset',
        _BilinAuthPage.login => 'login',
      };

  static bool _validPhone(String p) => RegExp(r'^1[3-9]\d{9}$').hasMatch(p);

  void _go(_BilinAuthPage page, {bool? bySms}) {
    setState(() {
      _page = page;
      if (bySms != null) _bySms = bySms;
      _error = '';
      _code.clear();
      _pwd.clear();
      _pwd2.clear();
    });
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final api = await bind.mainGetApiServer();
    if (!_active) return const {};
    final http.Response resp;
    try {
      resp = await http
          .post(Uri.parse('$api/api/bilin/$path'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw Exception('连不上服务器，请检查网络');
    }
    dynamic data;
    try {
      data = jsonDecode(decode_http_response(resp));
    } catch (_) {
      throw Exception('服务器返回出错（${resp.statusCode}），请稍后再试');
    }
    if (data is! Map<String, dynamic>) {
      throw Exception('服务器返回出错，请稍后再试');
    }
    if (resp.statusCode != 200 || data['error'] != null) {
      throw Exception('${data['error'] ?? '请求失败（${resp.statusCode}）'}');
    }
    return data;
  }

  Future<void> _sendCode() async {
    if (_sending || _busy || _countdown > 0) return;
    final purpose = _purpose;
    final phone = _phone.text.trim();
    if (!_validPhone(phone)) {
      setState(() => _error = '请输入正确的 11 位手机号');
      return;
    }
    setState(() {
      _sending = true;
      _error = '';
    });
    try {
      await _post('sms-code', {'phone': phone, 'purpose': purpose});
      if (!_active || _phone.text.trim() != phone || _purpose != purpose) return;
      showToast('验证码已发送');
      _countdown = 60;
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return t.cancel();
        setState(() => _countdown--);
        if (_countdown <= 0) t.cancel();
      });
    } catch (e) {
      if (_active) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final phone = _phone.text.trim();
    final pwd = _pwd.text;
    final code = _code.text.trim();
    final pwdLogin = _page == _BilinAuthPage.login && !_bySms;
    // 密码登录也允许老的用户名账号，其它情况必须是手机号
    if (pwdLogin ? phone.isEmpty : !_validPhone(phone)) {
      setState(() => _error = '请输入正确的 11 位手机号');
      return;
    }
    if (_needCode && code.length != 6) {
      setState(() => _error = '请输入 6 位验证码');
      return;
    }
    if (_needPwd && pwd.isEmpty) {
      setState(() => _error = '请输入密码');
      return;
    }
    if (_needPwd2) {
      if (pwd.length < 6 || pwd.length > 32) {
        setState(() => _error = '密码要 6～32 位');
        return;
      }
      if (pwd != _pwd2.text) {
        setState(() => _error = '两次输入的密码不一样');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      Map<String, dynamic> deviceInfo = {};
      try {
        deviceInfo = jsonDecode(bind.mainGetLoginDeviceInfo());
      } catch (_) {}
      final body = <String, dynamic>{
        'phone': phone,
        'id': await bind.mainGetMyId(),
        'uuid': await bind.mainGetUuid(),
        'deviceInfo': deviceInfo,
        if (_needCode) 'code': code,
        if (_needPwd) 'password': pwd,
      };
      final path = switch (_page) {
        _BilinAuthPage.register => 'register',
        _BilinAuthPage.reset => 'reset-pwd',
        _BilinAuthPage.login => _bySms ? 'login-sms' : 'login-pwd',
      };
      if (!_active) return;
      final data = await _post(path, body);
      if (!_active) return;
      final resp = gFFI.userModel.getLoginResponseFromAuthBody(data);
      if (resp.type == HttpType.kAuthResTypeToken &&
          resp.access_token != null) {
        await bind.mainSetLocalOption(
            key: 'access_token', value: resp.access_token!);
        await bind.mainSetLocalOption(
            key: 'user_info', value: jsonEncode(resp.user ?? {}));
        await bind.mainSetLocalOption(key: kBilinLastPhone, value: phone);
        await bilinSetMode(_mode);
        gFFI.groupModel.pull(force: true, quiet: true);
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
        showToast(switch (_page) {
          _BilinAuthPage.register => '注册成功，已登录',
          _BilinAuthPage.reset => '密码已重设，已登录',
          _BilinAuthPage.login => '登录成功',
        });
        return;
      }
      setState(() => _error = '登录失败，请稍后再试');
    } catch (e) {
      if (_active) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _deco(String hint, IconData icon, {Widget? suffix}) =>
      InputDecoration(
        hintText: hint,
        prefixIcon: Icon(icon, size: 20),
        suffixIcon: suffix,
        filled: true,
        fillColor: BilinColors.field(context),
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none),
      );

  Widget _modeOption(String value, String title, String desc) {
    final selected = _mode == value;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _mode = value),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: selected ? BilinColors.brand : BilinColors.border(context),
                width: selected ? 1.6 : 1),
            color: selected ? BilinColors.brand.withOpacity(0.06) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
                    size: 18,
                    color: selected ? BilinColors.brand : BilinColors.sub(context)),
                const SizedBox(width: 6),
                Text(title,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: BilinColors.text(context))),
              ]),
              const SizedBox(height: 4),
              Text(desc,
                  style: TextStyle(fontSize: 12, color: BilinColors.sub(context))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(String label, bool sms) {
    final selected = _bySms == sms;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: _busy || selected ? null : () => _go(_BilinAuthPage.login, bySms: sms),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 4, 2, 0),
        child: Column(children: [
          Text(label,
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  color: selected ? BilinColors.text(context) : BilinColors.sub(context))),
          const SizedBox(height: 6),
          Container(
              width: 28,
              height: 3,
              decoration: BoxDecoration(
                  color: selected ? BilinColors.brand : Colors.transparent,
                  borderRadius: BorderRadius.circular(2))),
        ]),
      ),
    );
  }

  Widget _codeRow() {
    final canSend = !_sending && _countdown <= 0 && !_busy;
    final field = TextField(
      controller: _code,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(6),
      ],
      onSubmitted: (_) => _needPwd ? null : _submit(),
      decoration: _deco('验证码', Icons.sms_outlined),
    );
    final button = OutlinedButton(
      onPressed: canSend ? _sendCode : null,
      style: OutlinedButton.styleFrom(
        foregroundColor: BilinColors.brand,
        padding: isMobile ? const EdgeInsets.symmetric(horizontal: 8) : null,
        side: BorderSide(
            color: canSend ? BilinColors.brand : BilinColors.border(context)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: _sending
          ? const SizedBox(
              width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : Text(_countdown > 0 ? '$_countdown 秒后重发' : '获取验证码',
              style: const TextStyle(fontSize: 14)),
    );
    return LayoutBuilder(builder: (context, constraints) {
      // Leave space for the leading icon and all six digits on small phones.
      if (isMobile &&
          (constraints.maxWidth < 270 ||
              MediaQuery.textScalerOf(context).scale(14) > 17)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field,
            const SizedBox(height: 8),
            ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48), child: button),
          ],
        );
      }
      return Row(children: [
        Expanded(child: field),
        const SizedBox(width: 10),
        SizedBox(height: 48, width: 116, child: button),
      ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isLogin = _page == _BilinAuthPage.login;
    final title = switch (_page) {
      _BilinAuthPage.register => '注册比邻远程账号',
      _BilinAuthPage.reset => '重设密码',
      _BilinAuthPage.login => '登录比邻远程',
    };
    final pwdHint = switch (_page) {
      _BilinAuthPage.register => isMobile ? '设置密码' : '设置密码（6～32 位）',
      _BilinAuthPage.reset => isMobile ? '新密码' : '新密码（6～32 位）',
      _BilinAuthPage.login => '密码',
    };
    final eye = IconButton(
      tooltip: _showPwd ? '隐藏密码' : '显示密码',
      icon: Icon(_showPwd ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          size: 20),
      onPressed: () => setState(() => _showPwd = !_showPwd),
    );
    return Dialog(
      insetPadding: isMobile ? const EdgeInsets.all(16) : null,
      backgroundColor: BilinColors.card(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SingleChildScrollView(child: SizedBox(
        width: 420,
        child: Padding(
          padding: isMobile
              ? const EdgeInsets.fromLTRB(18, 22, 18, 20)
              : const EdgeInsets.fromLTRB(28, 24, 28, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset('assets/icon.png', width: 30, height: 30),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(title,
                      style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: BilinColors.text(context))),
                ),
              ]),
              const SizedBox(height: 16),
              if (isLogin) ...[
                Wrap(spacing: 22, runSpacing: 8, children: [
                  _tab('密码登录', false),
                  _tab('验证码登录', true),
                ]),
                const SizedBox(height: 14),
              ],
              TextField(
                controller: _phone,
                autofocus: _phone.text.isEmpty,
                keyboardType: isLogin && !_bySms ? TextInputType.text : TextInputType.phone,
                inputFormatters: [LengthLimitingTextInputFormatter(32)],
                decoration: _deco('手机号', Icons.phone_iphone_outlined),
              ),
              if (_needCode) ...[
                const SizedBox(height: 12),
                _codeRow(),
              ],
              if (_needPwd) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _pwd,
                  autofocus: isLogin && _phone.text.isNotEmpty,
                  obscureText: !_showPwd,
                  inputFormatters: [LengthLimitingTextInputFormatter(32)],
                  onSubmitted: (_) => _needPwd2 ? null : _submit(),
                  decoration: _deco(pwdHint, Icons.lock_outline, suffix: eye)
                      .copyWith(
                    helperText: isMobile && _needPwd2 ? '密码长度为 6～32 位' : null,
                    helperMaxLines: 2,
                  ),
                ),
              ],
              if (_needPwd2) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _pwd2,
                  obscureText: !_showPwd,
                  inputFormatters: [LengthLimitingTextInputFormatter(32)],
                  onSubmitted: (_) => _submit(),
                  decoration: _deco('再输一次密码', Icons.lock_outline),
                ),
              ],
              if (isLogin && !_bySms)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy ? null : () => _go(_BilinAuthPage.reset),
                    child: Text('忘记密码？',
                        style: TextStyle(fontSize: 13, color: BilinColors.sub(context))),
                  ),
                ),
              if (!isMobile) ...[
                SizedBox(height: isLogin && !_bySms ? 4 : 18),
                Text('这台电脑的使用方式',
                    style: TextStyle(fontSize: 13, color: BilinColors.sub(context))),
                const SizedBox(height: 8),
                Row(children: [
                  _modeOption('both', '主控 + 被控', '能控制别人，也能被控制'),
                  const SizedBox(width: 10),
                  _modeOption('incoming', '仅被控', '只让别人控制这台电脑'),
                ]),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(_error,
                    style: const TextStyle(color: Color(0xFFE53935), fontSize: 13)),
              ],
              const SizedBox(height: 18),
              SizedBox(
                height: 46,
                child: ElevatedButton(
                  onPressed: _busy ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: BilinColors.brand,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : Text(
                          switch (_page) {
                            _BilinAuthPage.register => '注册并登录',
                            _BilinAuthPage.reset => '重设密码并登录',
                            _BilinAuthPage.login => '登录',
                          },
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _go(isLogin ? _BilinAuthPage.register : _BilinAuthPage.login,
                        bySms: false),
                child: Text(isLogin ? '没有账号？用手机号注册' : '已有账号？去登录',
                    style: const TextStyle(color: BilinColors.brand)),
              ),
              if (isIOS)
                TextButton(
                  onPressed: BilinLink.privacy.open,
                  child: Text(BilinLink.privacy.title),
                ),
            ],
          ),
        ),
      )),
    );
  }
}

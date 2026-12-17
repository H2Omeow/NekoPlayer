import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../cloud/cloud_files_client.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../widgets/settings_list.dart';
import 'meme_text.dart';

class CloudSponsorTab extends StatefulWidget {
  const CloudSponsorTab({super.key, required this.client, this.currentTier});
  final CloudFilesClient client;
  final String? currentTier;

  @override
  State<CloudSponsorTab> createState() => _CloudSponsorTabState();
}

class _CloudSponsorTabState extends State<CloudSponsorTab> {
  List<CloudTier>? _tiers;
  List<CloudOrder> _orders = const [];
  String? _error;
  int _months = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final tiers = await widget.client.pricing();
      final orders = await widget.client.myOrders();
      if (!mounted) return;
      setState(() {
        _tiers = tiers;
        _orders = orders;
        _error = null;
      });
    } on CloudException catch (error) {
      if (mounted) setState(() => _error = tr(error.message));
    }
  }

  Future<void> _order(CloudTier tier) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final id = await widget.client.createOrder(tier.id, _months);
      if (!mounted) return;
      await _pay(id, tier.price * _months);
    } on CloudException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(tr(error.message))));
    }
  }

  Future<void> _pay(String orderId, num amount) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _PayDialog(orderId: orderId, amount: amount, client: widget.client),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final tiers = _tiers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('赞赏 NekoPlayer'), style: text.titleLarge),
        const SizedBox(height: NekoSpace.xs),
        Text(
          tr('赞赏后文件数量和单个文件大小都不限，文件永不清理，每周还会送 1 张 5 小时重置卡。付款后上传截图，人工核对后开通。'),
          style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.6),
        ),
        const SizedBox(height: NekoSpace.lg),
        if (_error != null)
          Row(
            children: [
              Expanded(child: Text(_error!, style: TextStyle(color: colors.error))),
              TextButton(onPressed: _load, child: Text(tr('重试'))),
            ],
          )
        else if (tiers == null)
          const Center(child: CircularProgressIndicator())
        else ...[
          Wrap(
            spacing: NekoSpace.sm,
            children: [
              for (final months in const [1, 3, 6, 12])
                ChoiceChip(
                  label: Text(tr('{count} 个月', {'count': months})),
                  selected: _months == months,
                  onSelected: (_) => setState(() => _months = months),
                ),
            ],
          ),
          const SizedBox(height: NekoSpace.lg),
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth >= 720 ? 3 : 1;
              final width = (box.maxWidth - NekoSpace.md * (columns - 1)) / columns;
              return Wrap(
                spacing: NekoSpace.md,
                runSpacing: NekoSpace.md,
                children: [
                  for (final tier in tiers) SizedBox(width: width, child: _tierCard(tier)),
                ],
              );
            },
          ),
        ],
        const SizedBox(height: NekoSpace.xl),
        SettingsSection(
          title: tr('我的订单'),
          children: [
            if (_orders.isEmpty) SettingsTile(title: tr('还没有订单')),
            for (final order in _orders)
              SettingsTile(
                title: tr('{tier} × {count} 个月', {
                  'tier': _labelOf(order.tier),
                  'count': order.months,
                }),
                subtitle: [
                  order.id,
                  cloudDateLabel(order.createdAt),
                  if (order.rejectReason.isNotEmpty) order.rejectReason,
                ].join(' · '),
                trailing: order.status == 'pending' && !order.hasReceipt
                    ? FilledButton.tonal(
                        onPressed: () => _pay(order.id, order.amount),
                        child: Text(tr('去付款')),
                      )
                    : Text(cloudOrderStatus(order.status)),
              ),
          ],
        ),
      ],
    );
  }

  String _labelOf(String id) =>
      _tiers?.where((tier) => tier.id == id).firstOrNull?.label ?? id;

  Widget _tierCard(CloudTier tier) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final total = (tier.price * _months).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    Widget line(String label, int bytes, String note) => Padding(
      padding: const EdgeInsets.only(top: NekoSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              MemeText(
                formatCloudLimit(bytes),
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (note.isNotEmpty)
                MemeText(
                  tr(note),
                  style: text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                ),
            ],
          ),
        ],
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NekoSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(tier.label, style: text.titleMedium)),
                if (tier.id == widget.currentTier)
                  Text(tr('当前'), style: text.labelMedium?.copyWith(color: colors.primary)),
              ],
            ),
            const SizedBox(height: NekoSpace.xs),
            MemeText(
              tr('¥{price} / 月', {'price': tier.price}),
              style: text.headlineSmall,
            ),
            const SizedBox(height: NekoSpace.sm),
            line(tr('存储空间'), tier.storageBytes, tr(tier.storageNote)),
            line(tr('每 5 小时下载'), tier.fiveBytes, tr(tier.trafficNote)),
            line(tr('每周下载'), tier.weekBytes, tr(tier.trafficNote)),
            if (tier.weekCardDays > 0)
              Padding(
                padding: const EdgeInsets.only(top: NekoSpace.sm),
                child: Text(
                  tr('每 {days} 天送 1 张每周重置卡', {'days': tier.weekCardDays}),
                  style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
            const SizedBox(height: NekoSpace.lg),
            FilledButton(
              onPressed: () => _order(tier),
              child: Text(_months == 1 ? tr('去赞赏') : tr('去赞赏 ¥{total}', {'total': total})),
            ),
          ],
        ),
      ),
    );
  }
}

class _PayDialog extends StatefulWidget {
  const _PayDialog({required this.orderId, required this.amount, required this.client});
  final String orderId;
  final num amount;
  final CloudFilesClient client;

  @override
  State<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<_PayDialog> {
  bool busy = false;
  String? error;

  Future<void> _pick() async {
    final picked = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(label: tr('图片'), extensions: const ['png', 'jpg', 'jpeg']),
      ],
    );
    if (picked == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final png = picked.path.toLowerCase().endsWith('.png');
      await widget.client.uploadReceipt(
        widget.orderId,
        await File(picked.path).readAsBytes(),
        png ? 'image/png' : 'image/jpeg',
      );
      if (mounted) Navigator.pop(context);
    } on CloudException catch (failure) {
      if (mounted) setState(() => error = tr(failure.message));
    } on IOException {
      if (mounted) setState(() => error = tr('凭证上传失败'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _code(String kind, String label) => Expanded(
    child: Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(NekoRadius.control),
          child: Image.network(
            '${widget.client.baseUrl}/reward/$kind',
            height: 220,
            fit: BoxFit.contain,
            errorBuilder: (context, _, _) => SizedBox(
              height: 220,
              child: Center(child: Text(tr('收款码加载失败'))),
            ),
          ),
        ),
        const SizedBox(height: NekoSpace.sm),
        Text(label),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final amount = widget.amount.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    return AlertDialog(
      title: MemeText(tr('扫码支付 ¥{amount}', {'amount': amount})),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _code('wechat', tr('微信')),
                  const SizedBox(width: NekoSpace.lg),
                  _code('alipay', tr('支付宝')),
                ],
              ),
              const SizedBox(height: NekoSpace.lg),
              Text(tr('付款后上传支付截图，核对通过就会开通，通常几分钟到几小时。')),
              const SizedBox(height: NekoSpace.sm),
              SelectableText(
                tr('订单号 {id}', {'id': widget.orderId}),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: NekoSpace.sm),
                  child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('稍后再说'))),
        FilledButton(
          onPressed: busy ? null : _pick,
          child: Text(busy ? tr('上传中') : tr('我付好了，上传截图')),
        ),
      ],
    );
  }
}

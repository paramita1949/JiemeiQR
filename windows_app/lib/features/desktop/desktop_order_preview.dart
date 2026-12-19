import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_data.dart';
import 'desktop_dates.dart';
import 'desktop_status_badge.dart';

/// Stable multi-order overview. No autoplay while the operator reads or clicks.
class DesktopOrderPreview extends StatefulWidget {
  const DesktopOrderPreview(
      {super.key,
      required this.database,
      required this.onOpen,
      this.range,
      this.onOpenOrder,
      this.selectedOrderId});
  final AppDatabase database;
  final DateTimeRange? range;
  final int? selectedOrderId;
  final VoidCallback onOpen;
  final ValueChanged<int>? onOpenOrder;
  @override
  State<DesktopOrderPreview> createState() => _DesktopOrderPreviewState();
}

class _DesktopOrderPreviewState extends State<DesktopOrderPreview> {
  late Stream<List<DesktopOrderRow>> _stream;
  void _watch() => _stream = DesktopData(widget.database).watchOrders(
      limit: 50,
      orderId: widget.selectedOrderId,
      range: widget.range,
      createdDate: true);
  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(DesktopOrderPreview old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database ||
        old.range != widget.range ||
        old.selectedOrderId != widget.selectedOrderId) {
      _watch();
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Expanded(
                  child: Text(
                      widget.selectedOrderId == null
                          ? '按录入日期 · ${desktopRangeText(widget.range)}'
                          : '当前订单',
                      style: Theme.of(context).textTheme.bodySmall)),
              TextButton(onPressed: widget.onOpen, child: const Text('查看全部')),
            ])),
        Expanded(
            child: StreamBuilder<List<DesktopOrderRow>>(
                stream: _stream,
                builder: (context, s) {
                  if (s.hasError) {
                    return Center(
                        child: TextButton(
                            onPressed: () => setState(_watch),
                            child: const Text('订单读取失败，重试')));
                  }
                  if (!s.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (s.data!.isEmpty) {
                    return Center(
                        child: Text(widget.selectedOrderId == null
                            ? '暂无订单'
                            : '当前订单已移除'));
                  }
                  final rows = s.data!;
                  return Column(children: [
                    Expanded(
                        child: ListView.separated(
                            key: const ValueKey('desktop-preview-orders'),
                            itemCount: rows.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, i) {
                              final r = rows[i];
                              return InkWell(
                                  key:
                                      ValueKey('desktop-preview-order-${r.id}'),
                                  onTap: () => widget.onOpenOrder != null
                                      ? widget.onOpenOrder!(r.id)
                                      : widget.onOpen(),
                                  child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 10),
                                      child: Row(children: [
                                        Expanded(
                                            child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                              Text(r.waybill,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      fontSize: 18,
                                                      fontFamily: 'Consolas',
                                                      fontWeight:
                                                          FontWeight.w700)),
                                              Text(r.merchant,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      fontSize: 14)),
                                            ])),
                                        const SizedBox(width: 8),
                                        DesktopStatusBadge(status: r.status),
                                        const SizedBox(width: 12),
                                        SizedBox(
                                            width: 68,
                                            child: Text('${r.boxes} 箱',
                                                textAlign: TextAlign.right,
                                                style: const TextStyle(
                                                    fontSize: 17,
                                                    fontWeight:
                                                        FontWeight.w600))),
                                      ])));
                            })),
                    Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        child: Text(
                            rows.length == 50
                                ? '前 50 单 · 查看全部可翻页'
                                : '共 ${rows.length} 单',
                            style: Theme.of(context).textTheme.bodySmall)),
                  ]);
                })),
      ]);
}

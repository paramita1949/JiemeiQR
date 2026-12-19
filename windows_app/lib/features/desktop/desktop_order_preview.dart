import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_data.dart';
import 'desktop_dates.dart';
import 'desktop_status_badge.dart';

/// A single identifiable order in a small overview tile, not another order table.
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
      limit: 1,
      orderId: widget.selectedOrderId,
      range: widget.selectedOrderId == null ? widget.range : null,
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
                  child: Text(widget.selectedOrderId == null ? '订单速览' : '当前订单',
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
                  final r = s.data!.single;
                  return Semantics(
                      button: true,
                      label: '${r.merchant}，订单 ${r.waybill}，${r.boxes} 箱，打开详情',
                      child: InkWell(
                          key: ValueKey('desktop-preview-order-${r.id}'),
                          onTap: () {
                            if (widget.onOpenOrder != null) {
                              widget.onOpenOrder!(r.id);
                            } else {
                              widget.onOpen();
                            }
                          },
                          child: SingleChildScrollView(
                              child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(14, 4, 14, 12),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Text(r.merchant,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 21,
                                                fontWeight: FontWeight.w700)),
                                        const SizedBox(height: 6),
                                        Text(r.waybill,
                                            style: const TextStyle(
                                                fontFamily: 'Consolas',
                                                fontSize: 18,
                                                fontWeight: FontWeight.w600)),
                                        const SizedBox(height: 12),
                                        Wrap(
                                            alignment:
                                                WrapAlignment.spaceBetween,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            spacing: 8,
                                            runSpacing: 4,
                                            children: [
                                              DesktopStatusBadge(
                                                  status: r.status),
                                              Text('${r.boxes} 箱',
                                                  style: TextStyle(
                                                      fontSize: 27,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .primary)),
                                            ]),
                                        const SizedBox(height: 8),
                                        Text(desktopDate(r.date),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall),
                                      ])))));
                })),
      ]);
}

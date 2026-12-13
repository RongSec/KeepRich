import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../design.dart';

/// 自定义时间范围选择：底部卡片 + 三列滚轮（年 / 月 / 日）+ 取消/确定。
/// 参考用户手机自带记账 App 的「选择时间」样式：深色面板、大标题、
/// 底部两个大按钮（取消为灰、确定为系统蓝实心）。
class DateRangeSheet extends StatefulWidget {
  const DateRangeSheet({super.key, this.start, this.end});

  final DateTime? start;
  final DateTime? end;

  static Future<DateTimeRange?> show(BuildContext context,
      {DateTime? start, DateTime? end}) {
    return showModalBottomSheet<DateTimeRange>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => DateRangeSheet(start: start, end: end),
    );
  }

  @override
  State<DateRangeSheet> createState() => _DateRangeSheetState();
}

class _DateRangeSheetState extends State<DateRangeSheet> {
  late DateTime _start;
  late DateTime _end;
  bool _editingStart = true;

  static const _yearsBack = 6;
  final _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _start = widget.start ?? DateTime(_now.year, _now.month, 1);
    _end = widget.end ?? _now;
  }

  int get _year0 => _now.year - _yearsBack;
  List<int> get _years =>
      List<int>.generate(_yearsBack + 2, (i) => _year0 + i);
  List<int> get _months => List<int>.generate(12, (i) => i + 1);

  List<int> _daysOf(int y, int m) =>
      List<int>.generate(DateTime(y, m + 1, 0).day, (i) => i + 1);

  DateTime get _active => _editingStart ? _start : _end;

  void _setActive(DateTime d) {
    setState(() {
      if (_editingStart) {
        _start = d;
        if (_end.isBefore(d)) _end = d;
      } else {
        _end = d;
        if (_start.isAfter(d)) _start = d;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final y = _active.year, m = _active.month, d = _active.day;
    final days = _daysOf(y, m);
    final day = d > days.length ? days.length : d;

    return Container(
      decoration: BoxDecoration(
        color: Design.panel(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: const EdgeInsets.only(top: 10, bottom: 16),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: Design.hairline(context),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Text('选择时间', style: Design.title(context)),
            const SizedBox(height: 14),
            // 开始 / 结束 切换
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: _seg(
                      label: '开始',
                      date: _start,
                      active: _editingStart,
                      onTap: () => setState(() => _editingStart = true),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(Icons.arrow_forward,
                        size: 16, color: Design.secondaryText(context)),
                  ),
                  Expanded(
                    child: _seg(
                      label: '结束',
                      date: _end,
                      active: !_editingStart,
                      onTap: () => setState(() => _editingStart = false),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 190,
              child: Stack(
                children: [
                  // 选中行高亮
                  Center(
                    child: Container(
                      height: 40,
                      margin: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: Design.panelAlt(context),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: _wheel(
                          items: _years,
                          index: _years.indexOf(y).clamp(0, _years.length - 1),
                          suffix: '年',
                          onChanged: (i) => _setActive(
                              DateTime(_years[i], m, day)),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: _wheel(
                          items: _months,
                          index: m - 1,
                          suffix: '月',
                          onChanged: (i) {
                            final nm = _months[i];
                            final nd = _daysOf(y, nm);
                            _setActive(DateTime(
                                y, nm, day > nd.length ? nd.length : day));
                          },
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: _wheel(
                          items: days,
                          index: day - 1,
                          suffix: '日',
                          onChanged: (i) => _setActive(DateTime(y, m, days[i])),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Design.panelAlt(context),
                          foregroundColor: Design.primaryText(context),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('取消'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                        onPressed: () => Navigator.of(context).pop(
                            DateTimeRange(start: _start, end: _end)),
                        child: const Text('确定'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _seg({
    required String label,
    required DateTime date,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.14)
              : Design.panelAlt(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active
                ? Theme.of(context).colorScheme.primary
                : Colors.transparent,
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Design.caption(context)),
            const SizedBox(height: 2),
            Text(
              '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
              style: Design.money(context, size: 15),
            ),
          ],
        ),
      ),
    );
  }

  Widget _wheel({
    required List<int> items,
    required int index,
    required String suffix,
    required ValueChanged<int> onChanged,
  }) {
    return CupertinoPicker(
      scrollController: FixedExtentScrollController(
          initialItem: index.clamp(0, items.length - 1)),
      itemExtent: 40,
      magnification: 1.06,
      useMagnifier: true,
      selectionOverlay: const SizedBox.shrink(),
      onSelectedItemChanged: onChanged,
      children: [
        for (final v in items)
          Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('$v', style: Design.money(context, size: 18)),
                const SizedBox(width: 2),
                Text(suffix, style: Design.caption(context)),
              ],
            ),
          ),
      ],
    );
  }
}

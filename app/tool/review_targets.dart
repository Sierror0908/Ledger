// Optional companion to screenshots. A miss is a review lead, not a failure:
// stacked cards and items clipped by a scroll viewport intentionally overlap.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> recordTargets(WidgetTester t, String path) async {
  if (!const bool.fromEnvironment('LEDGER_REVIEW_TARGETS')) return;
  final view = Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio);
  final entries = <Map<String, Object>>[];
  final buttons = find.byWidgetPredicate(
    (w) =>
        w is GestureDetector &&
        (w.onTap != null || w.onLongPress != null || w.onDoubleTap != null),
  );
  for (final element in buttons.evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
    final center = box.localToGlobal(box.size.center(Offset.zero));
    if (!view.contains(center)) continue;
    final rect = Rect.fromPoints(
      box.localToGlobal(Offset.zero),
      box.localToGlobal(box.size.bottomRight(Offset.zero)),
    );
    if (!rect.isFinite || rect.isEmpty) continue;
    final labels = <String>[];
    void collect(Element child) {
      if (labels.length >= 3) return;
      final w = child.widget;
      if (w is Text && w.data != null) {
        labels.add(w.data!);
      } else {
        child.visitChildElements(collect);
      }
    }

    element.visitChildElements(collect);
    final hits = [
      for (final point in [
        center,
        center + Offset(rect.width * .3, 0),
        center - Offset(rect.width * .3, 0),
        center + Offset(0, rect.height * .3),
        center - Offset(0, rect.height * .3),
      ])
        t.hitTestOnBinding(point).path.any((e) => identical(e.target, box))
            ? '1'
            : '0',
    ];
    entries.add({
      'key': element.widget.key?.toString() ?? '',
      'label': labels.join(' | '),
      'b': [
        for (final p in [rect.left, rect.top, rect.right, rect.bottom])
          p.round(),
      ],
      'hits': hits.join(),
    });
  }
  await t.runAsync(() async {
    final file = File('$path.json');
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(entries));
  });
}

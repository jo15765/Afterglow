import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class GapExtentList extends SliverMultiBoxAdaptorWidget {
  const GapExtentList({
    super.key,
    required super.delegate,
    required this.rowExtent,
    this.gapAfter,
    this.gapExtent = 0,
  });

  final double rowExtent;

  final int? gapAfter;
  final double gapExtent;

  @override
  RenderGapExtentList createRenderObject(BuildContext context) =>
      RenderGapExtentList(
        childManager: context as SliverMultiBoxAdaptorElement,
        rowExtent: rowExtent,
        gapAfter: gapAfter,
        gapExtent: gapExtent,
      );

  @override
  void updateRenderObject(
      BuildContext context, RenderGapExtentList renderObject) {
    renderObject.update(
        rowExtent: rowExtent, gapAfter: gapAfter, gapExtent: gapExtent);
  }
}

class RenderGapExtentList extends RenderSliverFixedExtentBoxAdaptor {
  RenderGapExtentList({
    required super.childManager,
    required double rowExtent,
    int? gapAfter,
    double gapExtent = 0,
  })  : _rowExtent = rowExtent,
        _gapAfter = gapAfter,
        _gapExtent = gapExtent;

  double _rowExtent;
  int? _gapAfter;
  double _gapExtent;

  double get rowExtent => _rowExtent;

  int? get gapAfter => _gapExtent > 0 ? _gapAfter : null;
  double get gapExtent => _gapExtent;

  void update(
      {required double rowExtent, int? gapAfter, double gapExtent = 0}) {
    if (rowExtent == _rowExtent &&
        gapAfter == _gapAfter &&
        gapExtent == _gapExtent) {
      return;
    }
    _rowExtent = rowExtent;
    _gapAfter = gapAfter;
    _gapExtent = gapExtent;
    markNeedsLayout();
  }

  static const double _tolerance = 1e-10;

  double? _extentOf(int index, SliverLayoutDimensions _) =>
      index == gapAfter ? _rowExtent + _gapExtent : _rowExtent;

  @override
  ItemExtentBuilder get itemExtentBuilder => _extentOf;

  @override
  double? get itemExtent => null;

  double? get _gapEnd {
    final g = gapAfter;
    return g == null ? null : (g + 1) * _rowExtent + _gapExtent;
  }

  int _plainMin(double offset) {
    if (_rowExtent <= 0) return 0;
    final actual = offset / _rowExtent;
    final round = actual.round();
    if ((actual * _rowExtent - round * _rowExtent).abs() < _tolerance) {
      return round;
    }
    return actual.floor();
  }

  int _plainMax(double offset) {
    if (_rowExtent <= 0) return 0;
    final actual = offset / _rowExtent - 1;
    final round = actual.round();
    if ((actual * _rowExtent - round * _rowExtent).abs() < _tolerance) {
      return round < 0 ? 0 : round;
    }
    final up = actual.ceil();
    return up < 0 ? 0 : up;
  }

  @override
  double indexToLayoutOffset(double itemExtent, int index) {
    final g = gapAfter;
    return index * _rowExtent + (g != null && index > g ? _gapExtent : 0);
  }

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset, double itemExtent) {
    final g = gapAfter;
    final end = _gapEnd;
    if (g == null || end == null) return _plainMin(scrollOffset);

    if (scrollOffset < end - _tolerance) {
      final i = _plainMin(scrollOffset);
      return i < g ? i : g;
    }
    return _plainMin(scrollOffset - _gapExtent);
  }

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset, double itemExtent) {
    final g = gapAfter;
    final end = _gapEnd;
    if (g == null || end == null) return _plainMax(scrollOffset);
    if (scrollOffset <= end + _tolerance) {
      final i = _plainMax(scrollOffset);
      return i < g ? i : g;
    }
    return _plainMax(scrollOffset - _gapExtent);
  }

  @override
  double computeMaxScrollOffset(
      SliverConstraints constraints, double itemExtent) {
    final count = childManager.childCount;
    final g = gapAfter;
    return count * _rowExtent + (g != null && g < count ? _gapExtent : 0);
  }

  @override
  double estimateMaxScrollOffset(
    SliverConstraints constraints, {
    int? firstIndex,
    int? lastIndex,
    double? leadingScrollOffset,
    double? trailingScrollOffset,
  }) =>
      computeMaxScrollOffset(constraints, -1);
}

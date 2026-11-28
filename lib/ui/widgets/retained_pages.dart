import 'package:flutter/widgets.dart';

/// Lazily retains a small working set. Preview pages are ephemeral so their
/// timers, images and listeners are released as soon as navigation leaves them.
class RetainedPages extends StatefulWidget {
  const RetainedPages({
    super.key,
    required this.index,
    required this.builders,
    this.ephemeral = const {},
    this.capacity = 3,
  });

  final int index;
  final List<WidgetBuilder> builders;
  final Set<int> ephemeral;
  final int capacity;

  @override
  State<RetainedPages> createState() => _RetainedPagesState();
}

class _RetainedPagesState extends State<RetainedPages> {
  final _resident = <int>[];
  final _storage = PageStorageBucket();

  @override
  Widget build(BuildContext context) {
    _resident.removeWhere(
      (i) => i != widget.index && widget.ephemeral.contains(i),
    );
    _resident.remove(widget.index);
    _resident.add(widget.index);
    while (_resident.length > widget.capacity) {
      _resident.removeAt(0);
    }
    final tickerEnabled = TickerMode.of(context);
    return PageStorage(
      bucket: _storage,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final index in _resident)
            Offstage(
              key: PageStorageKey(index),
              offstage: index != widget.index,
              child: TickerMode(
                enabled: tickerEnabled && index == widget.index,
                child: ExcludeFocus(
                  excluding: index != widget.index,
                  child: Builder(builder: widget.builders[index]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

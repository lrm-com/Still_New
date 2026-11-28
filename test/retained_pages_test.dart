import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:still/ui/widgets/retained_pages.dart';

class _Page extends StatefulWidget {
  const _Page(this.index, this.live);
  final int index;
  final Set<int> live;
  @override
  State<_Page> createState() => _PageState();
}
class _PageState extends State<_Page> {
  @override
  void initState() { super.initState(); widget.live.add(widget.index); }
  @override
  void dispose() { widget.live.remove(widget.index); super.dispose(); }
  @override
  Widget build(BuildContext context) => Text('${widget.index}:${TickerMode.of(context)}');
}
void main() {
  testWidgets('pages are lazy, bounded and previews are disposed on navigation', (tester) async {
    final live = <int>{};
    Widget view(int selected) => MaterialApp(home: RetainedPages(index: selected,
      capacity: 2, ephemeral: const {2},
      builders: [for (var i = 0; i < 4; i++) (_) => _Page(i, live)]));
    await tester.pumpWidget(view(0)); expect(live, {0});
    await tester.pumpWidget(view(1)); expect(live, {0, 1});
    expect(find.text('0:false', skipOffstage: false), findsOneWidget);
    await tester.pumpWidget(view(2)); expect(live, {1, 2});
    await tester.pumpWidget(view(3)); expect(live, {1, 3});
    await tester.pumpWidget(const SizedBox()); expect(live, isEmpty);
  });
}

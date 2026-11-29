import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import 'merge/pdf_merge_screen.dart';
import 'split/pdf_split_screen.dart';

class PdfToolsScreen extends StatefulWidget {
  final ValueNotifier<int>? tabController;

  const PdfToolsScreen({super.key, this.tabController});

  @override
  State<PdfToolsScreen> createState() => _PdfToolsScreenState();
}

class _PdfToolsScreenState extends State<PdfToolsScreen> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _tab = widget.tabController?.value ?? 0;
    widget.tabController?.addListener(_onExternalTabChange);
  }

  @override
  void didUpdateWidget(covariant PdfToolsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabController != widget.tabController) {
      oldWidget.tabController?.removeListener(_onExternalTabChange);
      _tab = widget.tabController?.value ?? _tab;
      widget.tabController?.addListener(_onExternalTabChange);
    }
  }

  @override
  void dispose() {
    widget.tabController?.removeListener(_onExternalTabChange);
    super.dispose();
  }

  void _onExternalTabChange() {
    final next = widget.tabController?.value ?? 0;
    if (next != _tab && mounted) {
      setState(() => _tab = next.clamp(0, 1));
    }
  }

  void _selectTab(int idx) {
    if (_tab == idx) return;
    setState(() => _tab = idx);
    if (widget.tabController != null && widget.tabController!.value != idx) {
      widget.tabController!.value = idx;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final horizontalPad = MediaQuery.of(context).size.width < 600 ? 16.0 : 24.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: EdgeInsets.fromLTRB(horizontalPad, 12, horizontalPad, 0),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: border, width: 0.5)),
          ),
          child: Row(
            children: [
              _TabBtn(
                label: 'Merge',
                active: _tab == 0,
                onTap: () => _selectTab(0),
              ),
              const SizedBox(width: 24),
              _TabBtn(
                label: 'Split',
                active: _tab == 1,
                onTap: () => _selectTab(1),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: const [
              PdfMergeScreen(),
              PdfSplitScreen(),
            ],
          ),
        ),
      ],
    );
  }
}

class _TabBtn extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _TabBtn({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final inactiveColor =
        isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 56, minHeight: 48),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: active ? AppColors.teal : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            label,
            style: AppTypography.label.copyWith(
              color: active ? AppColors.teal : inactiveColor,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }
}

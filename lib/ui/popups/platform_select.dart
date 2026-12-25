import 'package:flutter/material.dart';

import '../platforms.dart';
import '../widgets.dart';

class PlatformSelectPanel extends StatelessWidget {
  const PlatformSelectPanel({
    super.key,
    required this.currentId,
    required this.onSelected,
    this.width = 180,
  });

  final String currentId;
  final ValueChanged<String> onSelected;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: popupSurface(context),
      borderRadius: BorderRadius.circular(kRadiusCard),
      elevation: 6,
      child: Container(
        width: width,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kRadiusCard),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final p in PlatformUI.all)
              InkWell(
                borderRadius: BorderRadius.circular(kRadiusButton),
                onTap: () => onSelected(p.id),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: p.id == currentId
                        ? scheme.primary.withValues(alpha: kTapAlpha)
                        : null,
                    borderRadius: BorderRadius.circular(kRadiusButton),
                  ),
                  child: Row(
                    children: [
                      PlatformBadge(plat: p, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child:
                            Text(p.label, style: const TextStyle(fontSize: 14)),
                      ),
                      if (p.id == currentId)
                        Icon(Icons.check, size: 16, color: scheme.primary),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

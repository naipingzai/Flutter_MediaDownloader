import 'package:flutter/material.dart';

import '../platforms.dart';
import '../glass/glass_components.dart';
import '../no_glass/no_glass_components.dart';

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
      type: MaterialType.transparency,
      child: GlassSurface(
        shape: GlassShape.panel,
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in PlatformUI.all)
                GlassTap(
                  onTap: () => onSelected(p.id),
                  child: Builder(
                    builder: (_) {
                      final row = Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        child: Row(
                          children: [
                            PlatformBadge(plat: p, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(p.label,
                                  style: const TextStyle(fontSize: 14)),
                            ),
                            if (p.id == currentId)
                              Icon(Icons.check, size: 16, color: scheme.primary),
                          ],
                        ),
                      );
                      if (p.id != currentId) return row;
                      return GlassSurface(
                        shape: GlassShape.inner,
                        tintColor: scheme.primary,
                        blur: false,
                        child: row,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

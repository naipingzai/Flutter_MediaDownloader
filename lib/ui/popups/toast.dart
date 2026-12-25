import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets.dart';

void showToast(BuildContext context, String message) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final entry = OverlayEntry(
    builder: (context) => Positioned.fill(
      child: IgnorePointer(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24,
                  96 + MediaQuery.paddingOf(context).bottom),
              child: Material(
                color: popupSurface(context),
                elevation: 6,
                borderRadius: BorderRadius.circular(kRadiusCard),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                  constraints: const BoxConstraints(maxWidth: 560),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(kRadiusCard),
                    border: Border.all(
                        color:
                            Theme.of(context).colorScheme.outlineVariant),
                  ),
                  child: Text(message,
                      style: const TextStyle(fontSize: 13),
                      textAlign: TextAlign.center),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  overlay.insert(entry);
  Timer(const Duration(milliseconds: 2400), () {
    if (entry.mounted) {
      entry.remove();
    }
  });
}


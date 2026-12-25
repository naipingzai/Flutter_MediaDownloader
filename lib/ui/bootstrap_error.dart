import 'package:flutter/material.dart';

import 'theme.dart';

class BootstrapErrorApp extends StatelessWidget {
  const BootstrapErrorApp({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline,
                    size: 48, color: AppTheme.brandPink),
                const SizedBox(height: 12),
                const Text('核心库初始化失败', style: TextStyle(fontSize: 18)),
                const SizedBox(height: 8),
                SelectableText(
                  message,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.lightTextDim,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

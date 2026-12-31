import 'package:flutter/material.dart';

import '../core/task_manager.dart';
import 'no_glass/no_glass.dart';

/// 前台保活的息屏显示层：纯黑全屏覆盖应用，点击任意位置恢复亮屏。
class BlackoutOverlay extends StatelessWidget {
  const BlackoutOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: TaskManager.instance.blackout,
      builder: (context, blackout, _) {
        if (!blackout) return const SizedBox.shrink();
        return Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => TaskManager.instance.exitBlackout(),
            child: NoGlass.surface(
              color: Colors.black,
              radius: 0,
              borderWidth: 0,
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

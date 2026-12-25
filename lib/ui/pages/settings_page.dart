import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/task_manager.dart';
import '../platforms.dart';
import '../widgets.dart';
import '../popups/anchored_popup.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late Settings _s;
  final _outDirCtrl = TextEditingController();
  final _layoutPopup = AnchoredPopup();
  final _namePopup = AnchoredPopup();
  final _defaultPlatPopup = AnchoredPopup();
  final _defaultPlatButtonKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _s = TaskManager.instance.settings;
    _outDirCtrl.text = _s.outputDir;
  }

  @override
  void dispose() {
    _layoutPopup.dispose();
    _namePopup.dispose();
    _defaultPlatPopup.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    _s.outputDir = _outDirCtrl.text.trim();
    await TaskManager.instance.updateSettings(_s);
  }

  Future<void> _pickBgImage() async {
    const group = XTypeGroup(
      label: '图片',
      extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
    );
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return;
    setState(() => _s.bgImagePath = file.path);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + DockSpace.of(context)),
      children: [
        _section(context, '外观', [
          const Text('背景色', style: TextStyle(fontSize: 14)),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < BackgroundPreset.colors.length; i++)
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _s.background = i);
                      _save();
                    },
                    child: Container(
                      margin: EdgeInsets.only(
                          right: i == BackgroundPreset.colors.length - 1
                              ? 0
                              : 6),
                      height: 30,
                      decoration: BoxDecoration(
                        color: BackgroundPreset.colors[i],
                        borderRadius: BorderRadius.circular(kRadiusMedia),
                        border: Border.all(
                          color: _s.background == i
                              ? scheme.primary
                              : scheme.outlineVariant,
                          width: _s.background == i ? 2 : 1,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: _s.background == i
                          ? Icon(Icons.check,
                              size: 16, color: scheme.onPrimary)
                          : null,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
              '${BackgroundPreset.labels[_s.background.clamp(0, BackgroundPreset.colors.length - 1)]}（深色模式下卡片仍为浅色）',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          const Text('背景图片', style: TextStyle(fontSize: 14)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _pickBgImage,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: scheme.outlineVariant),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(kRadiusButton)),
                ),
                icon: const Icon(Icons.image_outlined, size: 16),
                label: const Text('选择图片', style: TextStyle(fontSize: 13)),
              ),
              if (_s.bgImagePath.isNotEmpty)
                OutlinedButton(
                  onPressed: () {
                    setState(() => _s.bgImagePath = '');
                    _save();
                  },
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: scheme.outlineVariant),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(kRadiusButton)),
                  ),
                  child: const Text('清除', style: TextStyle(fontSize: 13)),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _s.bgImagePath.isEmpty
                ? '未设置；选择本地图片作为应用背景（重启后仍记忆）'
                : _s.bgImagePath,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ]),
        _section(context, '存储', [
          TextField(
            controller: _outDirCtrl,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              labelText: '输出目录',
              hintText: '默认 ~/MediaDownloader/output',
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(kRadiusButton)),
              isDense: true,
            ),
            onSubmitted: (_) => _save(),
          ),
        ]),
        const SizedBox(height: 14),
        _section(context, '媒体库', [
          SettingRow(
            title: '网格列数',
            subtitle: '详情页图片网格列数（2~8 列）',
            trailing: NumberStepper(
              value: _s.mediaImageColumns,
              min: 2,
              max: 8,
              onChanged: (v) {
                setState(() => _s.mediaImageColumns = v);
                _save();
              },
            ),
          ),
          SettingRow(
            title: '网格图片完整显示',
            subtitle: '开启=完整显示（空白以模糊图填充）；关闭=裁切填满',
            trailing: Switch(
              value: _s.mediaImageFitComplete,
              onChanged: (v) {
                setState(() => _s.mediaImageFitComplete = v);
                _save();
              },
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _section(context, '通用', [
          Row(
            children: [
              const Text('默认打开平台', style: TextStyle(fontSize: 14)),
              const Spacer(),
              CompositedTransformTarget(
                link: _defaultPlatPopup.link,
                child: OutlinedButton.icon(
                  key: _defaultPlatButtonKey,
                  onPressed: _toggleDefaultPlatPopup,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(color: scheme.outlineVariant),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(kRadiusButton)),
                  ),
                  icon: PlatformBadge(
                      plat: PlatformUI.byId(_s.defaultPlatform), size: 16),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(PlatformUI.byId(_s.defaultPlatform).label,
                          style: const TextStyle(fontSize: 13)),
                      Icon(
                          _defaultPlatPopup.isOpen
                              ? Icons.close
                              : Icons.arrow_drop_down,
                          size: 18),
                    ],
                  ),
                ),
              ),
            ],
          ),
          SettingRow(
            title: '下载进度按钮显示待下载数量',
            subtitle: '侧栏「下载进度」按钮右上角红色角标',
            trailing: Switch(
              value: _s.showPendingBadge,
              onChanged: (v) {
                setState(() => _s.showPendingBadge = v);
                _save();
              },
            ),
          ),
        ]),
        const SizedBox(height: 8),
        _section(context, '关于', [
          SettingRow(
            title: '应用描述',
            subtitle: 'MediaDownloader —— 多平台媒体下载器'
                '（抖音 / B站 / 小红书 / 微博 / 短剧 / HLS 直链）',
            trailing: const SizedBox.shrink(),
          ),
          SettingRow(
            title: '作者',
            subtitle: 'npznnz',
            trailing: const SizedBox.shrink(),
          ),
          SettingRow(
            title: 'GitHub',
            subtitle: 'github.com/naipingzai/Flutter_MediaDownloader',
            trailing: const SizedBox.shrink(),
          ),
          SettingRow(
            title: '免责声明',
            subtitle: '仅供个人学习与研究使用，请勿用于商业用途'
                '或侵犯他人权益的行为。下载内容版权归原作者所有。',
            trailing: const SizedBox.shrink(),
          ),
        ]),
      ],
    );
  }

  Widget _section(BuildContext context, String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(title,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ),
        CardBox(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    );
  }


  void _toggleDefaultPlatPopup() {
    final scheme = Theme.of(context).colorScheme;
    _defaultPlatPopup.toggle(
      context,
      anchorContext: _defaultPlatButtonKey.currentContext,
      estimatedSize: const Size(220, 240),
      panelBuilder: (context) => Material(
        color: popupSurface(context),
        borderRadius: BorderRadius.circular(kRadiusCard),
        elevation: 6,
        child: Container(
          width: 220,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusCard),
            border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in PlatformUI.all)
                InkWell(
                  borderRadius: BorderRadius.circular(kRadiusButton),
                  onTap: () {
                    setState(() => _s.defaultPlatform = p.id);
                    _save();
                    _defaultPlatPopup.close();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: _s.defaultPlatform == p.id
                          ? scheme.primary.withValues(alpha: kTapAlpha)
                          : null,
                      borderRadius: BorderRadius.circular(kRadiusButton),
                    ),
                    child: Row(
                      children: [
                        PlatformBadge(plat: p, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(p.label,
                              style: const TextStyle(fontSize: 14)),
                        ),
                        if (_s.defaultPlatform == p.id)
                          Icon(Icons.check,
                              size: 16, color: scheme.primary),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

}


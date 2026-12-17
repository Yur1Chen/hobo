import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/composer_models.dart';
import '../../data/repo.dart';
import '../../data/store.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 发布微博：文字 + 最多 9 张图 + 可见范围，退出时存草稿。
class ComposePage extends StatefulWidget {
  const ComposePage({
    super.key,
    this.initialText = '',
    this.initialImages = const [],
    this.draftTime,
  });

  final String initialText;
  final List<String> initialImages;

  /// 来源草稿的时间戳标识：只有从草稿箱打开时非空，发布成功后按此精确删除原草稿。
  final int? draftTime;

  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initialText,
  );
  final List<XFile> _images = [];
  final List<Uint8List> _previews = [];
  final List<String> _loadedInitialPaths = [];
  Future<void>? _restoreFuture;
  WeiboVisibility _visibility = WeiboVisibility.public;
  bool _publishing = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    if (widget.initialImages.isNotEmpty) {
      final restore = _restoreDraftImages();
      _restoreFuture = restore;
      unawaited(restore);
    }
  }

  Future<void> _restoreDraftImages() async {
    var missing = 0;
    for (final path in widget.initialImages) {
      if (_images.length >= 9) break;
      final file = File(path);
      if (!file.existsSync()) {
        missing++;
        continue;
      }
      try {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          missing++;
          continue;
        }
        _images.add(XFile(path, mimeType: _mimeOfPath(path)));
        _previews.add(bytes);
        _loadedInitialPaths.add(path);
      } on Object {
        missing++;
      }
    }
    if (!mounted) return;
    setState(() {});
    if (missing > 0) {
      showHoboToast(
        context,
        '有 $missing 张草稿图片已失效，已自动跳过',
        level: BannerLevel.warning,
      );
    }
  }

  static String _mimeOfPath(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pickImages() async {
    if (_images.length >= 9) return;
    try {
      final picked = await ImagePicker().pickMultiImage(
        imageQuality: 88,
        maxWidth: 2048,
        limit: 9 - _images.length,
      );
      for (final file in picked) {
        if (_images.length >= 9) break;
        final bytes = await file.readAsBytes();
        _images.add(file);
        _previews.add(bytes);
      }
      if (mounted) setState(() {});
    } on Object catch (e) {
      if (mounted) {
        showHoboToast(context, e.toString(), level: BannerLevel.error);
      }
    }
  }

  Future<void> _publish() async {
    final restore = _restoreFuture;
    if (restore != null) {
      await restore;
      if (!mounted) return;
    }
    final text = _text.text.trim();
    if (text.isEmpty && _images.isEmpty) {
      showHoboToast(context, '写点什么再发吧');
      return;
    }
    final repo = context.read<Repo>();
    if (!repo.hasSession()) {
      showHoboToast(context, '纯本地模式不能发微博，登录后可用', level: BannerLevel.warning);
      return;
    }
    setState(() => _publishing = true);
    try {
      final picIds = <String>[];
      for (var i = 0; i < _images.length; i++) {
        if (mounted) {
          showHoboToast(
            context,
            '正在上传图片 ${i + 1}/${_images.length}…',
          );
        }
        picIds.add(
          await repo.uploadImage(
            _previews[i],
            mime: _images[i].mimeType ?? 'image/jpeg',
          ),
        );
      }
      await repo.publish(
        text,
        picIds,
        visible: _visibility.code,
      );
      if (!mounted) return;
      if (widget.draftTime != null) {
        context.read<Store>().removeDraft(widget.draftTime!);
      }
      Navigator.of(context).pop(true);
      showHoboToast(context, '已发布');
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  bool _isUnchangedDraft(String text) {
    if (widget.draftTime == null) return false;
    if (text != widget.initialText.trim()) return false;
    if (_images.length != _loadedInitialPaths.length) return false;
    for (var i = 0; i < _images.length; i++) {
      if (_images[i].path != _loadedInitialPaths[i]) return false;
    }
    return true;
  }

  Future<bool> _onBack() async {
    final restore = _restoreFuture;
    if (restore != null) {
      await restore;
      if (!mounted) return false;
    }
    final text = _text.text.trim();
    if (text.isEmpty && _images.isEmpty) return true;
    if (_isUnchangedDraft(text)) return true;
    final keep = await showHoboConfirm(
      context,
      title: '保存草稿？',
      message: _images.isEmpty
          ? '没有发布的内容可以存进草稿箱'
          : '未发布的文字和 ${_images.length} 张图片都会存进草稿箱',
      confirmText: '存草稿',
      cancelText: '不保存',
    );
    if (keep == true && mounted) {
      final store = context.read<Store>();
      List<String> savedPaths = const [];
      if (_images.isNotEmpty) {
        try {
          savedPaths = await store.persistDraftImages([
            for (var i = 0; i < _images.length; i++)
              (
                bytes: _previews[i],
                sourcePath: _images[i].path,
                mime: _images[i].mimeType ?? _mimeOfPath(_images[i].path),
              ),
          ]);
        } on Object catch (e) {
          if (mounted) {
            showHoboToast(
              context,
              '保存草稿图片失败：$e',
              level: BannerLevel.error,
            );
          }
          // 图片没保存成功时不能继续覆盖原草稿或丢掉图片，留在发布页让用户重试/放弃。
          return false;
        }
      }
      final saved = store.addDraft(
        text,
        images: savedPaths,
        replaceTime: widget.draftTime,
      );
      if (mounted) {
        if (!saved) {
          showHoboToast(context, '草稿为空，未保存', level: BannerLevel.warning);
          return false;
        }
        showHoboToast(context, '已存为草稿');
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await _onBack();
        if (mounted && leave) Navigator.of(context).pop();
      },
      child: HoboPage(
        title: '发微博',
        leading: HoboBackButton(
          onPressed: () async {
            final leave = await _onBack();
            if (mounted && leave) Navigator.of(context).pop();
          },
        ),
        actions: [
          IconButton(
            onPressed: _publishing ? null : _publish,
            tooltip: '发布',
            icon: _publishing
                ? const ActivityIndicator(size: 18)
                : const GlyphIcon(HoboGlyphs.send, size: 22),
          ),
        ],
        body: ListView(
          padding: EdgeInsets.fromLTRB(16, pageTopInset(context), 16, 24),
          children: [
            HoboCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _text,
                    autofocus: true,
                    minLines: 6,
                    maxLines: 20,
                    decoration: const InputDecoration.collapsed(
                      hintText: '分享新鲜事…',
                    ),
                    style: AppTextStyle.body.of(context).copyWith(
                      fontSize: 16,
                      height: 1.5,
                      color: context.colorScheme.onSurface,
                    ),
                  ),
                  if (_previews.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _ImageGrid(
                      previews: _previews,
                      onRemove: (index) {
                        setState(() {
                          _images.removeAt(index);
                          _previews.removeAt(index);
                        });
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      IconButton(
                        onPressed: _pickImages,
                        tooltip: '添加图片',
                        icon: const GlyphIcon(HoboGlyphs.image, size: 22),
                      ),
                      Text(
                        '${_images.length}/9',
                        style: AppTextStyle.caption1.of(context).copyWith(
                          fontSize: 12,
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${_text.text.length}',
                        style: AppTextStyle.caption1.of(context).copyWith(
                          fontSize: 12,
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            HoboSection(
              title: '谁能看',
              children: [
                for (final visibility in WeiboVisibility.values)
                  HoboRow(
                    title: visibility.label,
                    subtitle: visibility.summary,
                    trailing: visibility == _visibility
                        ? GlyphIcon(
                            HoboGlyphs.check,
                            size: 20,
                            color: context.colorScheme.primary,
                          )
                        : null,
                    onPressed: () => setState(() => _visibility = visibility),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                '发表即表示同意微博社区公约。图片会先上传到微博图床再随正文提交。',
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 11,
                  height: 1.5,
                  color: context.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 选中的图片：三列预览，右上角可以删。
class _ImageGrid extends StatelessWidget {
  const _ImageGrid({required this.previews, required this.onRemove});

  final List<Uint8List> previews;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 手机上仍是三列；平板（单栏 840 / 双栏右半边）多摊几列，别把预览拉成大方块。
        final columns = gridColumnsFor(
          constraints.maxWidth,
          minTile: 96,
          max: 6,
        ).clamp(3, 6);
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
          ),
          itemCount: previews.length,
          itemBuilder: (context, index) {
            return Stack(
              fit: StackFit.expand,
              children: [
                ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(AppCorner.sm),
                  child: Image.memory(previews[index], fit: BoxFit.cover),
                ),
                Positioned(
                  right: 2,
                  top: 2,
                  child: GestureDetector(
                    onTap: () => onRemove(index),
                    child: Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: const ShapeDecoration(
                        color: Color(0xB3000000),
                        shape: AppShape.full,
                      ),
                      child: const GlyphIcon(
                        Glyphs.close,
                        size: 12,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

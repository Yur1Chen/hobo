package com.mambo.app

import androidx.core.content.FileProvider

/**
 * 专用的 FileProvider 子类。
 *
 * `image_picker_android` 在自己的清单里也注册了 `androidx.core.content.FileProvider`，
 * 这里若直接用基类声明第二个 provider，Manifest 合并时会因同一组件类冲突而报错；
 * 用独立子类注册即可避开这种冲突。
 */
class ShareFileProvider : FileProvider()

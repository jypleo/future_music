# FutureMusic 品牌资源

`logo.svg` 是用户提供的原始 SVG。`mark.svg` 提取相同主体图形供居中开屏使用，`wordmark.svg` 提取原品牌文字；保留原青蓝/紫/玫红渐变、高光与发光效果。

Flutter 和原生启动页使用预先导出的 PNG，保留 SVG 的 Gaussian blur、文字和渐变，不在运行时引入 SVG 滤镜兼容问题。Flutter 仅打包 mark / wordmark 的 1×、2×、3×；原 SVG 保留用于维护。

`tool/generate_brand_assets.cjs` 使用 Node.js + sharp 生成资源，在项目根目录运行：

```sh
node tool/generate_brand_assets.cjs
```

sharp 必须可被 Node 解析（本机可用 `NODE_PATH` 指向已安装的工具依赖）。构建 Flutter 本身无需 Node.js / sharp。脚本同时导出 iOS 所有图标尺寸、启动页与字标，以及 Android 各密度图标与启动图；iOS 图标已铺不透明底色，Android 12 和自适应图标的主体保留遮罩安全边距。

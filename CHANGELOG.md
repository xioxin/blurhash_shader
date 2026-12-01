## 1.0.0
Initial release

## 1.1.0
- 修复动态修改blurhash值时，不会更新的问题
- 优化Shader的加载方式与卸载方式，现在必须预加载Shader。
- 增加对Decoration的支持，增加过渡动画支持

<!-- EN: -->
- Fix the issue that the blurhash value will not be updated when it is dynamically modified
- Optimize the way of loading and unloading Shader, now Shader must be preloaded.
- Add support for Decoration and add support for transition animations

## 1.1.1
- 修复 BlurHashDecoration 位置发生偏移。

<!-- EN: -->
- Fix the position offset of BlurHashDecoration.

## 1.1.2
- 修复使用Impeller渲染引擎时显示异常。

<!-- EN: -->
- Fix the display exception when using the Impeller rendering engine.

## 1.2.0
- 新增 `BlurHashRenderMode` 与默认的 `texture` 渲染路径：用 shader 只渲染一次低分辨率纹理（每个网格单元 16 texel）并缓存，绘制时用
  `drawImageRect` 双线性放大。静态占位图每帧只需一个纹理 quad，相同 hash 的所有 widget 共用同一张纹理；在 Impeller 下（没有
  raster cache）收益尤其明显。
- 保留全分辨率路径：`BlurHashRenderMode.shader`（优化 shader）与 `BlurHashRenderMode.shaderClassic`（参考实现，用于对比）。
- 重写 `shaders/blurhash_64.frag`：用切比雪夫递推替换每个系数的两次 `cos`，去掉逐系数除法与 `floor`，每像素只需 2 次 `cos`。
  与参考实现的像素误差为 mean ≤ 0.02 / max ≤ 1（8bit 通道）。
- 新增 `shaders/blurhash_64_naive.frag`（原实现）用于保真度测试与 benchmark 对比。
- 性能：Colors uniform 只上传实际使用的系数（最多 256 → 3×系数 次 `setFloat`）；`FragmentShader` 实例全局共享
  （引擎在记录 draw 时拷贝 uniform），不再为每个 widget/每帧创建 shader。
- 性能：`BlurHashDecoration` 增加 `==`/`hashCode`，动画期间不再重复创建 BoxPainter；`lerp` 在数据未变化时短路。
- 性能：`decode83` 改为查表；`BlurHash.decode` 改为两层 LRU 缓存（按 hash + punch），避免每次 build 拼接字符串。
- 新增 `BlurHash.texelsPerCell`、`BlurHash.textureCacheCapacity`、`BlurHash.clearCaches()`。
- 新增 `benchmark` 示例页：微基准、保真度像素对比、`texelsPerCell` 扫描、场景 FrameTiming 采样。
- 纹理光栅化失败（无 GPU 上下文等）时自动回退到全分辨率 shader。
- 兼容性：最低 Flutter 版本提升到 3.10（`Picture.toImageSync`）。

<!-- EN: -->
- Add `BlurHashRenderMode` and a new default `texture` path: the shader renders a small texture once (16 texels per
  grid cell), the texture is cached and upscaled with a bilinear `drawImageRect`. Static placeholders cost one textured
  quad per frame and identical hashes share a single texture. This matters especially on Impeller, which has no raster cache.
- Keep the full resolution paths: `BlurHashRenderMode.shader` (optimized shader) and `BlurHashRenderMode.shaderClassic`
  (reference implementation, used for comparisons).
- Rewrite `shaders/blurhash_64.frag`: the cosine basis is evaluated with a Chebyshev recurrence instead of two `cos`
  calls per coefficient, removing the per-coefficient division and `floor` (two `cos` per fragment). Pixel error against
  the reference implementation is mean ≤ 0.02 / max ≤ 1 (8-bit channels).
- Add `shaders/blurhash_64_naive.frag` (the previous implementation) for fidelity tests and benchmarks.
- Performance: only the used coefficient colors are uploaded (up to 256 → 3 × coefficients `setFloat` calls); a single
  `FragmentShader` is shared process wide (the engine snapshots uniforms when a draw is recorded), so no shader is
  allocated per widget or per frame.
- Performance: `BlurHashDecoration` now implements `==`/`hashCode` so animated containers stop recreating box painters
  every frame, and `lerp` short circuits when nothing changed.
- Performance: `decode83` uses a lookup table; `BlurHash.decode` uses a two level LRU cache (hash + punch) and no longer
  builds a string per build.
- Add `BlurHash.texelsPerCell`, `BlurHash.textureCacheCapacity` and `BlurHash.clearCaches()`.
- Add a `benchmark` example page: micro benchmark, pixel fidelity comparison, `texelsPerCell` sweep and scene
  `FrameTiming` sampling.
- Fall back to the full resolution shader when offscreen texture rasterization is unavailable.
- Compatibility: the minimum Flutter version is now 3.10 (`Picture.toImageSync`).

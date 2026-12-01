BlurHash_Shader
------------

[![Pub Version (including pre-releases)](https://img.shields.io/pub/v/blurhash_shader?include_prereleases)](https://pub.dev/packages/blurhash_shader)

This package is a Flutter implementation of **BlurHash**, an algorithm for encoding images into a compact string representation. It is designed to create a visually appealing low-resolution placeholder for images while they are loading, leveraging the power of shaders to speed up rendering.

## Features

- **Shader generated textures**: the BlurHash is reconstructed by a fragment shader once, cached as a small texture, and then drawn with a single textured quad per frame.
- **Full resolution shader mode** for callers that need per-frame shader output.
- **No Flickering**: the component displays immediately without flickering or delays. (Requires shader preloading)
- **Transition support** through `BlurHashDecoration` and `AnimatedContainer`.

## Getting Started

### Installation

Add the following dependency to your `pubspec.yaml` file:

```yaml
dependencies:
  flutter:
    sdk: flutter
  blurhash_shader: any # or the latest version on Pub
```

Requires Flutter 3.10 or newer.

### Usage

To use the `BlurHash` widget in your application, follow these steps:

1. Import the package:

```dart
import 'package:blurhash_shader/blurhash_shader.dart';
```

2. Use the `BlurHash` widget in your Flutter tree:

```dart
BlurHash('LEHLk~WB2yk8pyo0adR*.7kCMdnj')
```

### Preload Shaders (Must)

To preload shaders and avoid flickering during their initial use, call the following method at the start of your application:

```dart
void main() async {
  await BlurHash.loadShader();
  runApp(MyApp());
}
```

### Render modes

```dart
enum BlurHashRenderMode {
  texture,        // default: rasterize once into a small texture, upscale with the GPU
  shader,         // full resolution optimized shader (Chebyshev recurrence)
  shaderClassic,  // full resolution reference shader (per-pixel cos/div/floor)
}
```

```dart
// Default fast path.
BlurHash('LEHLk~WB2yk8pyo0adR*.7kCMdnj')

// Old behavior: run the fragment shader for every frame at device resolution.
BlurHash(
  'LEHLk~WB2yk8pyo0adR*.7kCMdnj',
  renderMode: BlurHashRenderMode.shader,
)
```

`shaderClassic` exists for benchmarking and fidelity comparisons against the
reference implementation; it is not intended for production use.

### Tuning

```dart
// Texture resolution per BlurHash grid cell (default 16). Raising it improves
// fidelity for very large placeholders, lowering it reduces the one-time cost.
BlurHash.texelsPerCell = 16;

// Maximum number of cached textures (default 64).
BlurHash.textureCacheCapacity = 64;

// Drop decoded data and rasterized textures (e.g. after a hot reload).
BlurHash.clearCaches();
```

The texture fast path is used automatically. If the engine cannot rasterize an
offscreen texture (no GPU context, or a `PictureRasterizationException`), the
package transparently falls back to the full resolution shader.

### Use as Decoration

```dart
Container(
  width: 300,
  height: 300,
  decoration: BlurHashDecoration(
    hash: 'LEHLk~WB2yk8pyo0adR*.7kCMdnj',
  ),
);

AnimatedContainer(
  width: 300,
  height: 300,
  duration: Duration(seconds: 1),
  decoration: BlurHashDecoration(
    // change hash value to see the transition effect
    hash: 'LEHLk~WB2yk8pyo0adR*.7kCMdnj',
  ),
);
```

### Example

Here is a simple example of how to implement the `BlurHash` widget:

```dart
import 'package:flutter/material.dart';
import 'package:blurhash_shader/blurhash_shader.dart';

void main() async {
  // Preload shaders
  await BlurHash.loadShader();
  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: Text('BlurHash Example')),
        body: Center(
          child: SizedBox(
            width: 300,
            height: 300,
            child: BlurHash('LEHLk~WB2yk8pyo0adR*.7kCMdnj'),
          ),
        ),
      ),
    );
  }
}
```

### Contributing

Contributions are welcome! If you have suggestions or improvements, please fork the repository and submit a pull request.

### License

This project is licensed under the MIT License. See the [LICENSE](LICENSE) file for more details.

### Acknowledgments

- [BlurHash](https://blurha.sh/) for the original algorithm.
- [flutter_blurhash](https://pub.dev/packages/flutter_blurhash) for the initial implementation.
- Flutter community for their continuous support and contributions.

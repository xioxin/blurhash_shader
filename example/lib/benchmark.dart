import 'dart:async';
import 'dart:ui' as ui;

import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

const Map<String, String> _benchHashes = <String, String>{
  '4x3 (12 colors)': r'LEHLk~WB2yk8pyo0adR*.7kCMdnj',
  '9x6 (54 colors)':
      r'rLLXc8J7.Ao~9FIAkXITR,_3=|soM_M{bca#kCRj.9adD%IUs,%gi^R*n%-;RjMxtRbwRPkXofkCR3bbnO%Mx]MxRjazWXO@jFtSRjjYbbR5ozs:',
};

const List<int> _benchSizes = <int>[256, 512, 1024];
const List<int> _benchTexelsPerCell = <int>[8, 16, 32];
const int _warmupFrames = 2;
const int _measuredFrames = 5;
// Each measured picture draws the same tile this many times so that the fixed
// cost of allocating and flushing the offscreen surface is amortized; the
// reported time is per tile draw.
const int _drawRepeats = 8;

class _Diff {
  const _Diff({
    required this.mean,
    required this.p99,
    required this.max,
    required this.above2,
  });

  final double mean;
  final int p99;
  final int max;
  final double above2;

  String get summary => 'mean ${mean.toStringAsFixed(3)} · p99 $p99 · '
      'max $max · >2 ${(above2 * 100).toStringAsFixed(2)}%';
}

Future<Uint8List> _imageBytes(ui.Image image) async {
  final ByteData? data =
      await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

Future<_Diff> _diffOf(ui.Image a, ui.Image b) async {
  final Uint8List bytesA = await _imageBytes(a);
  final Uint8List bytesB = await _imageBytes(b);
  final int length =
      bytesA.length < bytesB.length ? bytesA.length : bytesB.length;
  int sum = 0;
  int max = 0;
  int above = 0;
  final List<int> values = List<int>.filled(length, 0);
  for (int i = 0; i < length; i++) {
    final int d = (bytesA[i] - bytesB[i]).abs();
    values[i] = d;
    sum += d;
    if (d > max) max = d;
    if (d > 2) above++;
  }
  values.sort();
  final int p99 =
      values[(values.length * 0.99).floor().clamp(0, values.length - 1)];
  return _Diff(
    mean: sum / length,
    p99: p99,
    max: max,
    above2: above / length,
  );
}

String _environmentLabel() {
  final Iterable<ui.FlutterView> views = ui.PlatformDispatcher.instance.views;
  final double dpr = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
  return '${defaultTargetPlatform.name} dpr=${dpr.toStringAsFixed(2)}';
}

String _formatSamples(List<double> samples) {
  if (samples.isEmpty) return '—';
  final List<double> sorted = List<double>.of(samples)..sort();
  double at(double p) => sorted[((sorted.length - 1) * p).round()];
  return 'p50 ${at(0.5).toStringAsFixed(2)} ms · '
      'p90 ${at(0.9).toStringAsFixed(2)} ms · '
      'max ${sorted.last.toStringAsFixed(2)} ms · n=${sorted.length}';
}

class _MicroResult {
  _MicroResult(this.hashLabel, this.mode, this.pixels, this.medianMs,
      this.minMs, this.floorMs);

  final String hashLabel;
  final BlurHashRenderMode mode;
  final int pixels;
  final double medianMs;
  final double minMs;

  /// Cost of the same measurement for a solid fill (offscreen surface +
  /// readback), i.e. the constant every mode pays at this size.
  final double floorMs;

  double get megapixelsPerSecond {
    final double pixelsTotal = pixels.toDouble() * pixels;
    return pixelsTotal / (medianMs * 1000);
  }

  /// Measurement minus the constant overhead; roughly the drawing cost.
  double get floorAdjustedMs {
    final double adjusted = medianMs - floorMs;
    return adjusted < 0 ? 0 : adjusted;
  }

  String get summary => '${medianMs.toStringAsFixed(3)} ms '
      '(min ${minMs.toStringAsFixed(3)}) · '
      'floor-adj ${floorAdjustedMs.toStringAsFixed(3)} ms · '
      '${megapixelsPerSecond.toStringAsFixed(1)} MPix/s';
}

class _FidelityResult {
  _FidelityResult(this.label, this.a, this.b, this.diff);

  final String label;
  final ui.Image a;
  final ui.Image b;
  final _Diff diff;
}

class _PrecisionResult {
  _PrecisionResult(this.texelsPerCell, this.textureLabel, this.milliseconds,
      this.diff, this.texture);

  final int texelsPerCell;
  final String textureLabel;
  final double milliseconds;
  final _Diff diff;
  final ui.Image texture;
}

class BenchmarkPage extends StatefulWidget {
  const BenchmarkPage({super.key});

  @override
  State<BenchmarkPage> createState() => _BenchmarkPageState();
}

class _BenchmarkPageState extends State<BenchmarkPage> {
  final ScrollController _pageScrollController = ScrollController();
  final ScrollController _sceneScrollController = ScrollController();
  final List<double> _rasterSamples = <double>[];
  final List<double> _buildSamples = <double>[];

  BlurHashRenderMode _sceneMode = BlurHashRenderMode.texture;
  List<_MicroResult> _microResults = <_MicroResult>[];
  final Map<int, double> _microFloors = <int, double>{};
  List<_FidelityResult> _fidelityResults = <_FidelityResult>[];
  List<_PrecisionResult> _precisionResults = <_PrecisionResult>[];
  ui.Image? _precisionReference;

  bool _busy = false;
  bool _sampling = false;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _refreshTimer?.cancel();
    for (final result in _fidelityResults) {
      result.a.dispose();
      result.b.dispose();
    }
    for (final result in _precisionResults) {
      result.texture.dispose();
    }
    _precisionReference?.dispose();
    _pageScrollController.dispose();
    _sceneScrollController.dispose();
    super.dispose();
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_sampling) return;
    for (final FrameTiming timing in timings) {
      _rasterSamples.add(timing.rasterDuration.inMicroseconds / 1000.0);
      _buildSamples.add(timing.buildDuration.inMicroseconds / 1000.0);
    }
  }

  Future<double> _measureColdTexture(BlurData data, {int samples = 3}) async {
    final List<double> times = <double>[];
    for (int i = 0; i < samples; i++) {
      BlurHash.clearCaches();
      final Stopwatch watch = Stopwatch()..start();
      final ui.Image image =
          await _renderImage(data, BlurHashRenderMode.texture, 256);
      await _syncImage(image);
      watch.stop();
      times.add(watch.elapsedMicroseconds / 1000.0);
      image.dispose();
    }
    times.sort();
    return times[times.length ~/ 2];
  }

  Future<ui.Image> _renderImage(
    BlurData data,
    BlurHashRenderMode mode,
    int pixels,
  ) async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);
    BlurHashPainter(data, null, mode)
        .paint(canvas, Size(pixels.toDouble(), pixels.toDouble()));
    final ui.Picture picture = recorder.endRecording();
    try {
      return await picture.toImage(pixels, pixels);
    } finally {
      picture.dispose();
    }
  }

  /// Reads the image back so that the GPU work is included in the measurement.
  ///
  /// `Picture.toImage` resolves as soon as the snapshot has been submitted on
  /// Impeller/Metal (iOS), so timing it alone reports submission cost only. A
  /// readback forces the engine to wait for the rasterized result, which makes
  /// the numbers comparable across backends. The readback itself is part of the
  /// measurement, but it is identical for every render mode at a given size, so
  /// relative comparisons remain valid (see the floor printed by the benchmark).
  Future<void> _syncImage(ui.Image image) async {
    await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  }

  /// Returns `(median, min)` of the per-draw cost in milliseconds.
  Future<List<double>> _measure(
    BlurData data,
    BlurHashRenderMode mode,
    int pixels,
  ) async {
    final List<int> samples = <int>[];
    final double side = pixels.toDouble();
    final BlurHashPainter painter = BlurHashPainter(data, null, mode);
    for (int i = 0; i < _warmupFrames + _measuredFrames; i++) {
      final ui.PictureRecorder recorder = ui.PictureRecorder();
      final Canvas canvas = Canvas(recorder);
      for (int repeat = 0; repeat < _drawRepeats; repeat++) {
        painter.paint(canvas, Size(side, side));
      }
      final ui.Picture picture = recorder.endRecording();
      final Stopwatch watch = Stopwatch()..start();
      final ui.Image image = await picture.toImage(pixels, pixels);
      await _syncImage(image);
      watch.stop();
      picture.dispose();
      image.dispose();
      if (i >= _warmupFrames) {
        samples.add(watch.elapsedMicroseconds ~/ _drawRepeats);
      }
    }
    samples.sort();
    return <double>[
      samples[samples.length ~/ 2] / 1000.0,
      samples.first / 1000.0,
    ];
  }

  /// Per-draw cost of a solid fill at [pixels], i.e. the measurement floor
  /// (offscreen surface + readback) that every mode pays at that size.
  Future<double> _measureFloor(int pixels) async {
    final List<int> samples = <int>[];
    final double side = pixels.toDouble();
    final Rect rect = Rect.fromLTWH(0, 0, side, side);
    final Paint paint = Paint()..color = const Color(0xFF336699);
    for (int i = 0; i < _warmupFrames + _measuredFrames; i++) {
      final ui.PictureRecorder recorder = ui.PictureRecorder();
      final Canvas canvas = Canvas(recorder);
      for (int repeat = 0; repeat < _drawRepeats; repeat++) {
        canvas.drawRect(rect, paint);
      }
      final ui.Picture picture = recorder.endRecording();
      final Stopwatch watch = Stopwatch()..start();
      final ui.Image image = await picture.toImage(pixels, pixels);
      await _syncImage(image);
      watch.stop();
      picture.dispose();
      image.dispose();
      if (i >= _warmupFrames) {
        samples.add(watch.elapsedMicroseconds ~/ _drawRepeats);
      }
    }
    samples.sort();
    return samples[samples.length ~/ 2] / 1000.0;
  }

  /// Paints every render mode a few times before measuring so that one time
  /// costs (shader/pipeline creation, GPU clock ramp up, first offscreen surface
  /// allocation) do not end up in the first measured series.
  Future<void> _warmUpRasterPipeline() async {
    final BlurData data = BlurHash.decode(_benchHashes.values.last);
    for (final BlurHashRenderMode mode in BlurHashRenderMode.values) {
      for (int i = 0; i < 3; i++) {
        final ui.Image image = await _renderImage(data, mode, 512);
        image.dispose();
      }
    }
  }

  Future<void> _runMicroBenchmark() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _microResults = <_MicroResult>[];
      _microFloors.clear();
    });
    final List<_MicroResult> results = <_MicroResult>[];
    try {
      debugPrint('micro env: ${_environmentLabel()}');
      await _warmUpRasterPipeline();
      // Size major so the floor is measured right next to the numbers it is
      // subtracted from (the device clock/thermal state drifts over time).
      for (final int pixels in _benchSizes) {
        final double floor = await _measureFloor(pixels);
        _microFloors[pixels] = floor;
        debugPrint('micro floor (solid fill + readback) · $pixels²: '
            '${floor.toStringAsFixed(3)} ms');
        if (!mounted) return;
        setState(() {});
        for (final MapEntry<String, String> entry in _benchHashes.entries) {
          final BlurData data = BlurHash.decode(entry.value);
          for (final BlurHashRenderMode mode in BlurHashRenderMode.values) {
            final List<double> timing = await _measure(data, mode, pixels);
            final _MicroResult result = _MicroResult(
                entry.key, mode, pixels, timing[0], timing[1], floor);
            results.add(result);
            debugPrint('micro ${result.hashLabel} · ${mode.name} · '
                '$pixels²: ${result.summary}');
            if (!mounted) return;
            setState(() {
              _microResults = List<_MicroResult>.of(results);
            });
          }
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _runFidelity() async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    try {
      final BlurData data = BlurHash.decode(_benchHashes.values.last);
      final ui.Image chebyshev =
          await _renderImage(data, BlurHashRenderMode.shader, 256);
      final ui.Image classic =
          await _renderImage(data, BlurHashRenderMode.shaderClassic, 256);
      final ui.Image texture =
          await _renderImage(data, BlurHashRenderMode.texture, 256);

      final List<_FidelityResult> results = <_FidelityResult>[
        _FidelityResult('Chebyshev vs reference (256x256)', chebyshev, classic,
            await _diffOf(chebyshev, classic)),
        _FidelityResult('Texture upscale vs full resolution (256x256)', texture,
            chebyshev, await _diffOf(texture, chebyshev)),
      ];
      for (final _FidelityResult old in _fidelityResults) {
        old.a.dispose();
        old.b.dispose();
      }
      if (!mounted) {
        for (final _FidelityResult result in results) {
          result.a.dispose();
          result.b.dispose();
        }
        return;
      }
      setState(() {
        _fidelityResults = results;
      });
      for (final _FidelityResult result in results) {
        debugPrint('fidelity ${result.label}: ${result.diff.summary}');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _runPrecisionSweep() async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    final int originalTexels = BlurHash.texelsPerCell;
    try {
      debugPrint('texels env: ${_environmentLabel()}');
      // Warm up so the first measured texture generation is not paying for the
      // one time shader/pipeline setup.
      for (int i = 0; i < 3; i++) {
        BlurHash.clearCaches();
        final ui.Image image = await _renderImage(
            BlurHash.decode(_benchHashes.values.last),
            BlurHashRenderMode.texture,
            256);
        image.dispose();
      }
      final BlurData data = BlurHash.decode(_benchHashes.values.last);
      final ui.Image reference =
          await _renderImage(data, BlurHashRenderMode.shader, 256);
      final List<_PrecisionResult> results = <_PrecisionResult>[];
      for (final int texels in _benchTexelsPerCell) {
        BlurHash.texelsPerCell = texels;
        final double coldMs = await _measureColdTexture(data);
        final ui.Image texture =
            await _renderImage(data, BlurHashRenderMode.texture, 256);
        final List<int> cells = <int>[data.gridExtent.x, data.gridExtent.y];
        results.add(_PrecisionResult(
          texels,
          '${cells[0] * texels}x${cells[1] * texels}',
          coldMs,
          await _diffOf(texture, reference),
          texture,
        ));
      }
      for (final _PrecisionResult old in _precisionResults) {
        old.texture.dispose();
      }
      final ui.Image? previousReference = _precisionReference;
      _precisionReference = reference;
      if (!mounted) {
        for (final _PrecisionResult result in results) {
          result.texture.dispose();
        }
        return;
      }
      setState(() {
        _precisionResults = results;
      });
      previousReference?.dispose();
      for (final _PrecisionResult result in results) {
        debugPrint('texels ${result.texelsPerCell} '
            '(${result.textureLabel}): cold ${result.milliseconds.toStringAsFixed(2)} ms, '
            '${result.diff.summary}');
      }
    } finally {
      BlurHash.texelsPerCell = originalTexels;
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _runEverything() async {
    await _runMicroBenchmark();
    if (!mounted) return;
    await _runFidelity();
    if (!mounted) return;
    await _runPrecisionSweep();
  }

  Future<void> _startSceneSampling() async {
    _rasterSamples.clear();
    _buildSamples.clear();
    _sampling = true;
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
    setState(() {});

    // Bring the scene grid into view so it is actually attached to the tree
    // before the automatic scrolling starts.
    if (_pageScrollController.hasClients) {
      await _pageScrollController.animateTo(
        _pageScrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;

    _rasterSamples.clear();
    _buildSamples.clear();
    unawaited(_scrollBackAndForth());
    Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      _refreshTimer?.cancel();
      setState(() {
        _sampling = false;
      });
      debugPrint('scene ${_sceneMode.name} (48 tiles, ${_environmentLabel()}): '
          'raster ${_formatSamples(_rasterSamples)} | '
          'build ${_formatSamples(_buildSamples)}');
    });
  }

  Future<void> _scrollBackAndForth() async {
    for (int i = 0; i < 2; i++) {
      if (!mounted || !_sceneScrollController.hasClients) return;
      final double target =
          i.isEven ? _sceneScrollController.position.maxScrollExtent : 0;
      await _sceneScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 1500),
        curve: Curves.linear,
      );
    }
  }

  Widget _sectionTitle(String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (subtitle.isNotEmpty)
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _metricRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(width: 300, child: Text(label)),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('BlurHash Benchmark')),
      body: ListView(
        controller: _pageScrollController,
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _sectionTitle(
                    'About',
                    'Measure on a real device in profile mode: '
                        'flutter run --profile -d <device>',
                  ),
                  const Text(
                    'The micro benchmark rasterizes a fixed resolution with '
                    'Picture.toImage repeatedly and reads the result back inside the '
                    'timed window to force GPU completion (on iOS/Metal toImage returns '
                    'at submission time, which would otherwise report meaningless '
                    'sub-0.1 ms numbers). The readback costs the same for every mode at a '
                    'given size; each run prints the solid fill "floor" so it can be '
                    'subtracted.',
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      FilledButton.icon(
                        onPressed: _busy ? null : _runEverything,
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Run all'),
                      ),
                      OutlinedButton(
                        onPressed: _busy ? null : _runMicroBenchmark,
                        child: const Text('Micro'),
                      ),
                      OutlinedButton(
                        onPressed: _busy ? null : _runFidelity,
                        child: const Text('Fidelity'),
                      ),
                      OutlinedButton(
                        onPressed: _busy ? null : _runPrecisionSweep,
                        child: const Text('Texture precision'),
                      ),
                    ],
                  ),
                  if (_busy) const LinearProgressIndicator(minHeight: 2),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _sectionTitle(
                      'Micro benchmark (256 / 512 / 1024 px, median)',
                      '$_warmupFrames warmup + $_measuredFrames sampled frames, each '
                          'frame drawn $_drawRepeats times to amortize the offscreen surface'),
                  if (_microResults.isEmpty)
                    const Text('Not run yet')
                  else ...<Widget>[
                    const Text(
                        'Absolute numbers include the offscreen surface + readback '
                        'cost; floor-adj subtracts the solid fill floor. Compare modes '
                        'at the same size.'),
                    if (_microFloors.isNotEmpty)
                      Text(
                        'floor: ${_microFloors.entries.map((MapEntry<int, double> e) => '${e.key}² ${e.value.toStringAsFixed(3)} ms').join(' · ')}',
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 11),
                      ),
                  ],
                  if (_microResults.isNotEmpty)
                    ..._microResults.map((_MicroResult result) => _metricRow(
                          '${result.hashLabel} · ${result.mode.name} · '
                          '${result.pixels}²',
                          result.summary,
                        )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _sectionTitle(
                      'Fidelity', '9x6 grid, per pixel sRGB comparison'),
                  if (_fidelityResults.isEmpty)
                    const Text('Not run yet')
                  else
                    ..._fidelityResults.map((_FidelityResult result) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            _metricRow(result.label, result.diff.summary),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: <Widget>[
                                  RawImage(
                                      image: result.a, width: 96, height: 96),
                                  const SizedBox(width: 8),
                                  RawImage(
                                      image: result.b, width: 96, height: 96),
                                ],
                              ),
                            ),
                            const Divider(),
                          ],
                        )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _sectionTitle(
                      'Texture precision',
                      'Cold start cost per texelsPerCell (median of 3 runs, including '
                          'the offscreen surface) and pixel difference'),
                  if (_precisionResults.isEmpty)
                    const Text('Not run yet')
                  else
                    ..._precisionResults
                        .map((_PrecisionResult result) => _metricRow(
                              'texels/cell ${result.texelsPerCell} '
                                  '(${result.textureLabel})',
                              '${result.milliseconds.toStringAsFixed(2)} ms · '
                                  '${result.diff.summary}',
                            )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _sectionTitle('Scene benchmark',
                      '48 placeholders, FrameTiming samples'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      DropdownButton<BlurHashRenderMode>(
                        value: _sceneMode,
                        onChanged: (BlurHashRenderMode? mode) {
                          if (mode == null) return;
                          setState(() {
                            _sceneMode = mode;
                          });
                        },
                        items: BlurHashRenderMode.values
                            .map((BlurHashRenderMode mode) =>
                                DropdownMenuItem<BlurHashRenderMode>(
                                  value: mode,
                                  child: Text(mode.name),
                                ))
                            .toList(),
                      ),
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_startSceneSampling()),
                        child: Text(_sampling ? 'Sampling...' : 'Sample 3 s'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _metricRow('raster', _formatSamples(_rasterSamples)),
                  _metricRow('build', _formatSamples(_buildSamples)),
                  const SizedBox(height: 8),
                  const Text(
                      'Scrolling the list itself produces frames; keep the same '
                      'scroll path when comparing modes.'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                height: 420,
                child: GridView.builder(
                  controller: _sceneScrollController,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    crossAxisSpacing: 4,
                    mainAxisSpacing: 4,
                  ),
                  itemCount: 48,
                  itemBuilder: (BuildContext context, int index) {
                    final String hash = _benchHashes.values
                        .elementAt(index % _benchHashes.length);
                    return BlurHash(hash, renderMode: _sceneMode);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

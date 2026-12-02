import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _hashA = r'LEHLk~WB2yk8pyo0adR*.7kCMdnj';
const String _hashB =
    r'rLLXc8J7.Ao~9FIAkXITR,_3=|soM_M{bca#kCRj.9adD%IUs,%gi^R*n%-;RjMxtRbwRPkXofkCR3bbnO%Mx]MxRjazWXO@jFtSRjjYbbR5ozs:';

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 120, height: 120, child: child),
      ),
    ),
  );
}

void main() {
  setUpAll(BlurHash.loadShader);

  testWidgets('renders a BlurHash placeholder with the texture path',
      (WidgetTester tester) async {
    await tester.pumpWidget(_wrap(const BlurHash(_hashA)));
    await tester.pump();
    expect(find.byType(BlurHash), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders the full resolution shader modes',
      (WidgetTester tester) async {
    for (final BlurHashRenderMode mode in <BlurHashRenderMode>[
      BlurHashRenderMode.shader,
      BlurHashRenderMode.shaderClassic,
    ]) {
      await tester.pumpWidget(_wrap(BlurHash(_hashA, renderMode: mode)));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: mode.name);
    }
  });

  testWidgets('animates between two hashes', (WidgetTester tester) async {
    Widget build(String hash, BlurHashRenderMode mode) {
      return MaterialApp(
        home: Scaffold(
          body: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 120,
              height: 120,
              decoration: BlurHashDecoration(hash, renderMode: mode),
            ),
          ),
        ),
      );
    }

    for (final BlurHashRenderMode mode in <BlurHashRenderMode>[
      BlurHashRenderMode.texture,
      BlurHashRenderMode.shader,
    ]) {
      await tester.pumpWidget(build(_hashA, mode));
      await tester.pump();
      await tester.pumpWidget(build(_hashB, mode));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: mode.name);
    }
  });
}

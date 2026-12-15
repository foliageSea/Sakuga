import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga/features/player/native/player_assets.dart';

void main() {
  test('super resolution modes contain ordered shader pipelines', () {
    expect(superResolutionShaderAssets[SuperResolutionMode.off], isEmpty);
    expect(
      superResolutionShaderAssets[SuperResolutionMode.efficiency],
      containsAllInOrder([
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_M.glsl',
        'Anime4K_Upscale_CNN_x2_M.glsl',
        'Anime4K_AutoDownscalePre_x2.glsl',
      ]),
    );
    expect(
      superResolutionShaderAssets[SuperResolutionMode.quality],
      containsAllInOrder([
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_VL.glsl',
        'Anime4K_Upscale_CNN_x2_VL.glsl',
        'Anime4K_AutoDownscalePre_x2.glsl',
      ]),
    );
    expect(superResolutionShaderAssets[SuperResolutionMode.artCnnEfficiency], [
      'ArtCNN_C4F16.glsl',
    ]);
    expect(superResolutionShaderAssets[SuperResolutionMode.artCnnQuality], [
      'ArtCNN_C4F32.glsl',
    ]);
    expect(superResolutionShaderAssets[SuperResolutionMode.fsrcnnxEfficiency], [
      'FSRCNNX_x2_8-0-4-1.glsl',
    ]);
    expect(superResolutionShaderAssets[SuperResolutionMode.fsrcnnxQuality], [
      'FSRCNNX_x2_16-0-4-1.glsl',
    ]);
  });

  test('every configured shader asset exists on disk', () {
    for (final mode in SuperResolutionMode.values) {
      final shaders = superResolutionShaderAssets[mode];
      expect(shaders, isNotNull, reason: 'Missing shader mapping for $mode');
      for (final name in shaders!) {
        expect(
          File('assets/shaders/$name').existsSync(),
          isTrue,
          reason: 'Missing shader asset assets/shaders/$name',
        );
      }
    }
  });
}

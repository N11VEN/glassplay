# GlassPlay — Текущий статус (v1.0.4+5)

## Постоянное правило релизов
- Любое изменение кода в конце работы обязательно оформляется новым OTA-релизом в `https://github.com/N11VEN/glassplay/releases` с повышенной версией в `pubspec.yaml` и прикреплённым `glassplay-vX.Y.Z-arm64.apk`.

## Актуальный релиз и проверки
- GitHub: `https://github.com/N11VEN/glassplay`
- Релиз: `https://github.com/N11VEN/glassplay/releases/tag/v1.0.4` (`glassplay-v1.0.4-arm64.apk`, `40.65 МБ` вместо прежних `68.6 МБ`)
- `flutter test`: `00:00 +10: All tests passed!`
- `flutter analyze`: 0 errors, 0 warnings (`12 issues found`, только info hints).

## Оптимизации в v1.0.4+5
1. **Облегчение APK (`68.6 МБ` → `40.65 МБ`)**:
   - `android/app/build.gradle.kts` (`packaging.jniLibs.excludes`) + `proguard-rules.pro`: вырезаны лишние ABI (`x86`, `x86_64`, `armeabi-v7a`, `mips`), оставлен только `arm64-v8a`; включены `isMinifyEnabled = true` (R8) и `isShrinkResources = true`.
   - Сборка со `--split-debug-info=build/debug-info` (отладочные символы Dart вынесены из `libapp.so`).
2. **Мгновенный неблокирующий старт**:
   - `lib/main.dart`: убрана блокирующая инициализация Rust-ядра, шейдеров и `getDeviceCapabilities` до `runApp()`.
   - `lib/ui/screens/home_screen.dart`: `_bootCoreAsync()` поднимает Rust-ядро и шейдеры параллельно в фоне после показа первого кадра; вкладки «Библиотека», «TorrServer» и «Настройки» создаются лениво при первом переключении.
   - `TorrentForegroundService` больше не висит в фоне в простое — запускается только при старте торрента (`HomeScreen`, `MediaDetailScreen`) и останавливается при пустом списке активных торрентов.
3. **Мгновенный кэш каталога**:
   - `lib/core/services/stremio_service.dart` (`CatalogItem.toJson`) и `lib/ui/screens/catalog_screen.dart`: витрина TMDB кэшируется в `SharedPreferences` и рисуется сразу при открытии, а актуальные данные подгружаются тихо в фоне.

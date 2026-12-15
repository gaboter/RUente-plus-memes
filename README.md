# Gallery Mem

Офлайн-галерея фото и видео для Android: без аккаунта, без облака и без
телеметрии. Лента по датам, альбомы (папки устройства), Memories, поиск
лиц и умный поиск по смыслу работают прямо на телефоне.

Gallery Mem — форк [Ente Photos](https://github.com/ente/ente)
(мобильное приложение Photos из монорепозитория Ente), распространяется по
лицензии **GNU AGPL-3.0** (см. [LICENSE](LICENSE)).

## Что изменено относительно Ente

- Только локальный режим: нет входа, регистрации, синхронизации, бэкапа,
  подписок, семейных планов, шаринга и публичных ссылок.
- Удалены Sentry, Firebase/push, проверка обновлений, карта и поиск по
  местам.
- Сетевой доступ из приложения закрыт программно (`NetworkPolicy`):
  единственное исключение — загрузка ML-моделей по кнопке
  «Скачать модели» в *Настройки → Машинное обучение*. Разрешение INTERNET
  оставлено только ради этой загрузки.
- Своё имя, иконка и applicationId `com.gallerymem.app`.

## Модели

Модели не входят в APK и скачиваются один раз по кнопке (~250 МБ):

| Назначение | Файл | Источник |
|---|---|---|
| Поиск по смыслу (изображение) | `mobileclip_s2_image_gelu_opset20.onnx` | models.ente.com (Apple MobileCLIP S2) |
| Поиск по смыслу (текст) | `mobileclip_s2_text_opset18_quant.onnx` + `bpe_simple_vocab_16e6.txt` | models.ente.com |
| Обнаружение лиц | `yolov5s_face_640_640_static_b1.onnx` | models.ente.com |
| Эмбеддинги лиц | `mobilefacenet_portable_static_b1.onnx` | models.ente.com |

Каталог моделей с размерами и SHA-256: `rust/crates/ml/src/assets.rs`.
Замена CLIP на мультиязычную модель для русского поиска — следующий этап
(см. [OFFLINE_PLAN.md](OFFLINE_PLAN.md)).

## Сборка

Нужны: Flutter 3.47.8, JDK 17, Android SDK (platform 36, build-tools 36),
NDK 28.2.13676358, Rust (stable) с целями `aarch64-linux-android` и
`armv7-linux-androideabi`. На Windows для хост-сборки Rust нужен MinGW-w64
(`gcc`, `dlltool` в PATH) или MSVC Build Tools.

```sh
cd mobile && flutter pub get
cd ../rust && RUSTC_BOOTSTRAP=1 cargo codegen frb photos   # Dart-обвязка Rust-моста
cd ../mobile/apps/photos && flutter build apk
```

APK: `mobile/apps/photos/build/app/outputs/flutter-apk/app-release.apk`.
`flutter build apk --split-per-abi` даёт отдельные APK меньшего размера.

Подпись: без файла `mobile/apps/photos/android/key.properties` release-сборка
подписывается debug-ключом. Для своей подписи создайте его:

```properties
storeFile=/path/to/release.jks
storePassword=...
keyAlias=...
keyPassword=...
```

## Структура

- `mobile/apps/photos` — Flutter-приложение.
- `mobile/packages` — общие Dart-пакеты.
- `rust/` — ML (ONNX Runtime), векторный поиск, memories и др., через
  flutter_rust_bridge.

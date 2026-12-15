# Gallery Mem

Офлайн-галерея фото и видео для Android: без аккаунта, без облака и без
телеметрии. Лента по датам, альбомы (папки устройства), Memories, лица,
умный поиск по смыслу на русском и английском и автосортировка мемов
работают прямо на телефоне.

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
- Поиск по смыслу на мультиязычном CLIP (M-CLIP) вместо англоязычного
  MobileCLIP; при смене модели индекс автоматически пересобирается.
- Мемы (*Настройки → Мемы*): классификатор «мем / не мем» поверх
  CLIP-эмбеддингов (zero-shot по русским и английским промптам +
  логистическая регрессия, дообучаемая на ваших ответах на телефоне),
  экран предпросмотра с галочками, перенос в `Pictures/Memes` через
  MediaStore с журналом и отменой, автозапуск после индексации и вопрос
  «Это мем?» в шторке для новых скачанных картинок (Да / Нет, смахивание =
  нет).

## Модели

Модели не входят в APK и скачиваются один раз по кнопке (~270 МБ):

| Назначение | Файл | Источник |
|---|---|---|
| Поиск по смыслу (изображение) | `mclip_vit_b32_image_int8.onnx` | релиз [`models-mclip-v1`](https://github.com/gaboter/RUente-plus-memes/releases/tag/models-mclip-v1): OpenAI CLIP ViT-B/32 (MIT), int8 |
| Поиск по смыслу (текст, мультиязычный) | `mclip_text_multilingual_int8.onnx` + `mclip_text_tokenizer.json` | тот же релиз: sentence-transformers `clip-ViT-B-32-multilingual-v1` (Apache-2.0), int8 |
| Обнаружение лиц | `yolov5s_face_640_640_static_b1.onnx` | models.ente.com |
| Эмбеддинги лиц | `mobilefacenet_portable_static_b1.onnx` | models.ente.com |

Каталог моделей с размерами и SHA-256: `rust/crates/ml/src/assets.rs`.
Почему M-CLIP: сравнение с SigLIP 2 / SigLIP multilingual на реальных
фото и русских запросах — в [OFFLINE_PLAN.md](OFFLINE_PLAN.md).

## Сборка

Нужны: Flutter 3.47.8, JDK 17, Android SDK (platform 36, build-tools 36),
NDK 28.2.13676358, Rust (stable) с целями `aarch64-linux-android` и
`armv7-linux-androideabi`. На Windows для хост-сборки Rust нужен MinGW-w64
(`gcc`, `dlltool` в PATH) или MSVC Build Tools.

```sh
cd mobile && flutter pub get
cd ../rust && RUSTC_BOOTSTRAP=1 cargo codegen frb photos   # Dart-обвязка Rust-моста
cd ../mobile/apps/photos && flutter build apk --split-per-abi --target-platform android-arm,android-arm64
```

APK: `mobile/apps/photos/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
(≈150 МБ) и `app-armeabi-v7a-release.apk`. Без `--split-per-abi` получится
один APK со всеми архитектурами (≈360 МБ).

## Выпуск обновлений

Приложение раз в сутки (и по кнопке в *Настройки → О приложении*)
проверяет релизы этого репозитория с тегом `app-v<версия>` и предлагает
установить APK под архитектуру телефона. Чтобы выпустить обновление:

1. Поднять `version:` в `mobile/apps/photos/pubspec.yaml` (например,
   `0.1.1+2`; номер сборки должен расти).
2. Собрать подписанные APK командой выше.
3. Создать релиз `app-v0.1.1` и приложить файлы, в имени которых есть
   `arm64-v8a` и `armeabi-v7a`.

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

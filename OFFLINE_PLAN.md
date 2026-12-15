# План: офлайн-галерея на базе Ente Photos

Этап 0 — разведка (выполнено, ничего не удалено). Пути ниже относительно `mobile/apps/photos`, если не указано иное.

## Что нашлось

**Репозиторий.** Это монорепо Ente (243 МБ, ~9.5 тыс. файлов): `server`, `web`, `desktop`, `cli`, `infra`, `apple`, `android` (отдельное Kotlin-приложение), `architecture`, `docs`, `.github`, `rust`, `mobile`. Последний коммит — апстримный; своих изменений (русский, мемы) в форке пока нет.

**Что реально нужно для сборки Photos под Android:**
- `mobile/` — Dart-workspace (единый `mobile/pubspec.lock`), `mobile/cargokit`, `mobile/packages/*`, `mobile/apps/photos`.
- `rust/` — **обязателен**. ML (ONNX через крейт `ort`), векторная БД, поиск, memories, rewind, карта-кластеры, дедуп, motion photo идут через flutter_rust_bridge (`rust/bindings/frb/photos`, `rust/crates/{ml,photos,vecdb,...}`). Сгенерированный Dart (`lib/src/rust/`, `mobile/packages/frb/lib`) в git не лежит — генерируется `cargo codegen frb photos` в `rust/`.
- Остальное (`server`, `web`, `desktop`, `cli`, `infra`, `apple`, верхний `android`, `architecture`, `docs`, CI) сборкой не используется.

**Режим без аккаунта уже есть** и довольно развит: `AppMode.localGallery` (`lib/app_mode.dart`, ключ `ls.app_mode`), глобальный геттер `isLocalGalleryMode` (`lib/service_locator.dart:133`, ~250 проверок в 82 файлах). Свои БД: `ente.offline_files.db`, `ente.ml.offline.db`, `ente.memories.offline.db`. Без аккаунта уже работают: сетка, папки устройства, просмотр фото/видео, локальная корзина, лица/люди (локальная кластеризация), semantic search, memories, карта. Выбор «лендинг или галерея» — `lib/ui/tabs/home_widget.dart:1039`; кнопка «без аккаунта» — `lib/ui/home/landing_page_widget.dart:164`; включение режима — `lib/ui/home/grant_permissions_widget.dart:329`.

**ML.** CLIP = MobileCLIP S2: image `mobileclip_s2_image_gelu_opset20.onnx` (143 МБ), text `mobileclip_s2_text_opset18_quant.onnx` (67 МБ), BPE-словарь OpenAI CLIP (только английский). Вход 256×256, только /255, эмбеддинг 512, L2-норма. Каталог моделей — `rust/crates/ml/src/assets.rs`; скачивание с `models.ente.com` при первом запуске. Токенизатор — самописный BPE в `rust/crates/ml/src/clip/tokenizer.rs`. Хранение — таблица `clip(file_id, embedding, ml_version)` (`rust/crates/photos/src/ml_db/schema.rs`), версия `CLIP_ML_VERSION = 1` (Rust) и `clipMlVersion = 1` (Dart). Поиск — `semantic_search_service.dart`, порог 0.175, без top-k. Подборки Discover (там уже есть «memes»), Memories и Rewind используют **заранее посчитанные int8 текст-эмбеддинги**, вшитые в Rust-код (`rust/crates/photos/src/{discover,memories}/text_embeddings.rs`, `rewind/queries.rs`) — их придётся перегенерировать новой моделью. Лица — отдельные модели (YOLOv5-face 32 МБ, MobileFaceNet 5 МБ, плюс модели питомцев) и от CLIP не зависят. Контроль батареи уже есть (`device_health_policy.dart`: ≥20 %, температура ≤42 °C), пауза — `MlRunControl`.

## Классификация кода

| Категория | Где | Что делаем |
|---|---|---|
| Аккаунт/вход | `lib/ui/account`, `lib/services/account`, `lib/emergency`, `packages/{accounts,account_settings,legacy}`, Rust `accounts/session/recovery/...` | удалить |
| Синхронизация/бэкап | `lib/services/sync/remote_sync_service`, `diff_fetcher`, `trash_sync_service`, `lib/module/{upload,download}`, `collections_service`, `lib/gateways/*`, `packages/backup_exclusion` | удалить; **оставить** `local_sync_service`, `sync/import/` |
| Шифрование | `plugins/ente_crypto` (+ `flutter_sodium`), `packages/ente_crypto_*` | удалить по мере вырезания синка; скрытые файлы завязаны на серверные коллекции — переделать на локальное скрытие или убрать |
| Платежи | `lib/ui/{payment,family,growth}`, `billing_service`, `in_app_purchase`, разрешение BILLING | удалить |
| Шаринг | `lib/ui/{sharing,social}`, `library_sharing*`, `memory_share_service`, `contacts`, `packages/{contacts,sharing,qr,ente_qr*}`, Feed-вкладка | удалить |
| Сеть/телеметрия | `lib/core/network`, `packages/network`, Sentry (`core/error-reporting`, `io.sentry.dsn`), Firebase push (`push_service`, `google-services.json`), `update_service`, cast (`plugins/ente_cast`), webview | удалить |
| Локальная галерея | `lib/ui/{viewer,home,tabs,collections,map,tools,rewind,...}`, `services/machine_learning`, memories, search, `lib/db`, плагины `ffmpeg`, `media_extension`, `panorama_viewer`, `ente_photos_platform`, `ente_background_manager`, пакеты `ui`, `ente_components`, `strings`, `lock_screen` и др. | оставить |

## План этапов (каждый подэтап — сборка `flutter build apk` + отдельный коммит)

**Подготовка.** Поставить тулчейн: Flutter 3.47.8, JDK 17, Android SDK + NDK, Rust (rustup, цели `aarch64-linux-android`, `armv7-linux-androideabi`), `flutter_rust_bridge_codegen` 2.13.0. Ветка `offline-gallery`. Первая «опорная» сборка без изменений — чтобы отличать наши поломки от исходных.

**Этап 1 — вычистить лишнее**
- 1a. Удалить из репо всё, кроме `mobile/` (только `apps/photos` и нужные ему пакеты) и `rust/` (только крейты, нужные Photos). Удалить приложения `auth`, `locker`, CLI/ensu/web-биндинги Rust, CI. LICENSE и упоминание форка оставить.
- 1b. Сделать `localGallery` единственным режимом: приложение стартует сразу в галерею (после выдачи доступа к медиа), без лендинга/логина. Затем постепенно схлопнуть ветки `isLocalGalleryMode`, удалить Feed, бэкап, коллекции на сервере, шаринг, платежи, семейные планы, рефералы, cast, вход из настроек.
- 1c. Убрать сеть: Sentry, Firebase, push, update-checker, webview, dio-клиенты к API; разрешения INTERNET, ACCESS_NETWORK_STATE, BILLING; Rust-модули сети/крипты. Скачивание моделей — см. решение ниже.
- 1d. Ребрендинг: applicationId, имя, иконка (свои, без лого Ente), убрать альтернативные иконки Ente; флейворы свести к одному. В «О приложении» и README — «форк Ente, AGPL-3.0, исходники: ...».
- 1c'. **Карту удалить полностью** (решение пользователя: геометки не используются): вкладка/экраны карты, `flutter_map`, OSM-тайлы, настройки карты, а также поиск по местам и загрузку базы городов (`assets.ente.com/location`).
- 1e. Проверка на устройстве: просмотр фото/видео, альбомы, лица, memories.

**Этап 2 — русский поиск**
- Сравнение кандидатов (размер, лицензия, качество на русском, скорость) — коротким бенчмарком на ПК на ~50 фото и русских запросах, затем замер на телефоне:

| Модель | Лицензия | Эмбеддинг | Комментарий |
|---|---|---|---|
| SigLIP 2 base/16-256 multilingual | Apache-2.0 | 768 | **предварительный фаворит**: хорошее качество, мультиязычная. Минус: текстовый энкодер тяжёлый из-за словаря Gemma 256k (int8 ~ 250–300 МБ); можно урезать словарь до ru/en-токенов |
| jina-clip-v2 | CC-BY-NC-4.0 | 1024 (Matryoshka до 64) | сильная, но некоммерческая лицензия плохо сочетается с AGPL-раздачей; ~0.9 млрд параметров — тяжело для телефона |
| M-CLIP (XLM-R + ViT-B/32) | MIT | 512 | лёгкий image-энкодер, но качество на русском ниже, два разных репо для энкодеров |
| ruCLIP (ai-forever) | см. репо | 512 | только русский — английские запросы и подборки пострадают |

  Цифры выше — по памяти, проверю на этапе 2 по карточкам моделей.
- Экспорт выбранной модели в ONNX (image + text), int8-квантизация, проверка, что `ort`/XNNPACK на Android их тянет.
- Токенизатор: заменить самописный BPE на HF `tokenizers` (Rust-крейт) с `tokenizer.json` модели; препроцессинг под модель (размер, mean/std).
- Обобщить размерность эмбеддинга (512 захардкожено в Rust и vecdb) и порог похожести (у SigLIP другая шкала).
- Версионирование: `CLIP_ML_VERSION`/`clipMlVersion` → 2 плюс запись «id модели» в БД; при несовпадении — удалить старые эмбеддинги, кэш текстовых запросов, vecdb-индекс и переиндексировать.
- Перегенерировать вшитые текст-эмбеддинги Discover/Memories/Rewind новой моделью, добавить русские подписи.
- Проверка запросами «кот на диване», «закат на море», «скриншот переписки», «чек из магазина».

**Этап 3 — папка мемов**
- Классификатор поверх уже посчитанных эмбеддингов: (1) zero-shot по набору рус/англ промптов с настраиваемым порогом; (2) логистическая регрессия на эмбеддингах, дообучаемая на телефоне по отметкам «мем / не мем», веса — в локальной БД. Итоговый скор — комбинация, пока отметок мало — только zero-shot.
- Запуск: кнопка «Собрать мемы», опция «автоматически после индексации», пункт в поиске.
- Экран предпросмотра с галочками → перемещение в `Pictures/Memes` через MediaStore (`RELATIVE_PATH` + `MediaStore.createWriteRequest` на Android 11+, системный диалог подтверждения) → журнал операций с кнопкой «Отменить».
- Подтверждения и снятые галочки — обучающие примеры.

**Общее.** Индексация уже фоновая с учётом батареи и паузы — добавлю явный переключатель «пауза» и опцию «только на зарядке». README: что это, как собрать, какие модели и откуда, лицензия.

## Принятые решения

- Тулчейн ставится в `C:\dev` (Flutter 3.47.8, JDK 17, Android SDK/NDK 28.2, Rust с GNU-хостом).
- Модели — по кнопке «Скачать модели»; источник — исходный хост, если доступен (models.ente.com / Hugging Face), иначе зеркало в GitHub Releases. INTERNET остаётся только ради этой загрузки.
- Карта и поиск по местам — удаляются.
- Название: **Gallery Mem**, applicationId `com.gallerymem.app`.
- Проверка на телефоне Poco X3 Pro по USB.
- Коммиты — локально в ветку `offline-gallery`, без push.

## Итоги этапа 2 (русский поиск)

Сравнение на 300 фото владельца и 12 русских запросах (попаданий в топ-6 из 72): SigLIP 2 base ≈15–18, SigLIP v1 multilingual ≈27, **M-CLIP B/32 multilingual ≈36**, MobileCLIP S2 на английских запросах ≈43. Выбран M-CLIP (MIT/Apache-2.0): int8-квантизация своими силами (91 + 129 МБ), модели опубликованы в релизе `models-mclip-v1` этого репозитория. Версия CLIP-индекса = 2 + `clipModelId`; при смене модели эмбеддинги удаляются и всё переиндексируется. Пороги сходства пересчитаны сопоставлением квантилей (≈ 0.175 + 0.4 × старое значение). Стенд для сравнения — `C:\dev\bench` (локально, не в репозитории).

## Исходные вопросы (закрыты)

1. **Тулчейн.** Flutter, JDK, Android SDK/NDK и Rust на машине не установлены (~15–20 ГБ). Ставлю сам (winget / официальные архивы)?
2. **Модели и INTERNET.** Разрешение INTERNET в Android нельзя выдать «только для загрузки». Варианты: (а) все модели внутри APK — INTERNET полностью убираем, APK ~500–600 МБ с SigLIP 2; (б) кнопка «Скачать модели» — INTERNET остаётся, но весь остальной сетевой код вырезан; (в) импорт файлов моделей с телефона через файловый выбор — INTERNET не нужен, APK маленький.
3. **Карта.** Тайлы грузятся с openstreetmap.org. Без сети: (а) карта только из кэша/пустая подложка с точками; (б) вшить мир в низком разрешении (зум 0–6, ~20–50 МБ); (в) убрать карту, оставить поиск по местам.
4. **Бренд:** название и applicationId (например, «Галерея» / `com.example.gallery`).
5. **Устройство для проверки:** есть ли Android-телефон с отладкой по USB (adb установлен)? Без него могу проверять только сборку и эмулятор.
6. **Git:** коммиты локально в ветку `offline-gallery`, без push — ок?

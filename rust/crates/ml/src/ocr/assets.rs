use std::time::Instant;

use ente_assets::download::CancellationToken;
use ente_assets::{Asset, AssetFile, AssetStore};

use super::OcrModelPaths;
use crate::error::{MlError, MlResult};

const MODELS: &str = "models";

struct OcrModelFile {
    key: &'static str,
    name: &'static str,
    url: &'static str,
    size: u64,
    sha256: &'static str,
}

const DETECTION: OcrModelFile = OcrModelFile {
    key: "ppocrv5_det_fixed_v1",
    name: "det.onnx",
    url: "https://models.ente.com/det_fixed_v1.onnx",
    size: 5_548_458,
    sha256: "f655f119225b579fa8c3cbf64f6bb7cf56a26c9dc211706a25234d70a543ec8c",
};

const CLASSIFICATION: OcrModelFile = OcrModelFile {
    key: "ppocrv5_cls_fixed_v1",
    name: "cls.onnx",
    url: "https://models.ente.com/cls_fixed_v1.onnx",
    size: 590_475,
    sha256: "378d52a73263828d08d4dda37f1d0aac2e36cbd486fdc6351bf309d515610654",
};

/// Reads Russian, Ukrainian, Belarusian, Bulgarian and English. Ente's own
/// recognizer knows Chinese and Latin, but no Cyrillic.
const RECOGNITION: OcrModelFile = OcrModelFile {
    key: "eslav_ppocrv5_mobile_rec",
    name: "rec.onnx",
    url: "https://huggingface.co/PaddlePaddle/eslav_PP-OCRv5_mobile_rec_onnx/resolve/9a32171fc5718746875e1a261818884517975013/inference.onnx",
    size: 7_887_627,
    sha256: "b3018ef2b09a0250b6e0c8e871c927098363e5fd4df890cc68e8358eb0aaf1bd",
};

const CATALOG: [&OcrModelFile; 3] = [&DETECTION, &CLASSIFICATION, &RECOGNITION];

impl OcrModelFile {
    fn asset(&self) -> Asset {
        #[expect(
            clippy::expect_used,
            reason = "The built-in OCR catalog has valid asset keys and checksums"
        )]
        Asset::file(
            vec![MODELS.to_string(), self.key.to_string()],
            AssetFile {
                name: self.name.to_string(),
                url: self.url.to_string(),
                size: self.size,
                sha256: self.sha256.to_string(),
            },
        )
        .expect("valid OCR model catalog")
    }

    fn path(&self, store: &AssetStore) -> String {
        #[expect(
            clippy::expect_used,
            reason = "The filename and asset come from the same OCR catalog entry"
        )]
        store
            .file_path(&self.asset(), self.name)
            .expect("OCR model file")
            .to_string_lossy()
            .into_owned()
    }
}

pub fn model_assets() -> Vec<Asset> {
    CATALOG.iter().map(|file| file.asset()).collect()
}

pub fn is_detector_downloaded(store: &AssetStore) -> bool {
    store.is_downloaded(&DETECTION.asset())
}

pub fn is_downloaded(store: &AssetStore) -> bool {
    CATALOG
        .iter()
        .all(|file| store.is_downloaded(&file.asset()))
}

pub async fn ensure_models(
    store: &AssetStore,
    include_recognizer: bool,
) -> MlResult<OcrModelPaths> {
    let files = if include_recognizer {
        &CATALOG[..]
    } else {
        &CATALOG[..1]
    };
    let missing: Vec<(&OcrModelFile, Asset)> = files
        .iter()
        .map(|file| (*file, file.asset()))
        .filter(|(_, asset)| !store.is_downloaded(asset))
        .collect();
    if missing.is_empty() {
        log::info!("ocr models: using cached copies");
    } else {
        for (file, _) in &missing {
            log::info!(
                "ocr models: downloading {} ({} bytes) from {}",
                file.name,
                file.size,
                file.url
            );
        }
        let start = Instant::now();
        let assets: Vec<Asset> = missing.iter().map(|(_, asset)| asset.clone()).collect();
        store
            .download(&assets, |_| {}, CancellationToken::default())
            .await
            .map_err(|error| MlError::Runtime(format!("ocr model download failed: {error}")))?;
        log::info!(
            "ocr models: downloaded {} file(s) in {}ms",
            assets.len(),
            start.elapsed().as_millis()
        );
    }
    Ok(OcrModelPaths {
        detection: DETECTION.path(store),
        classification: if include_recognizer {
            CLASSIFICATION.path(store)
        } else {
            String::new()
        },
        recognition: if include_recognizer {
            RECOGNITION.path(store)
        } else {
            String::new()
        },
    })
}

#[cfg(test)]
mod tests {
    use std::fs;
    use std::path::Path;

    use super::*;

    fn cache_model(store: &AssetStore, model: &OcrModelFile) {
        let asset = model.asset();
        fs::create_dir_all(store.asset_dir(&asset)).unwrap();
        fs::write(model.path(store), b"cached model").unwrap();
    }

    #[test]
    fn detector_availability_requires_the_published_file() {
        let root = tempfile::tempdir().unwrap();
        let store = AssetStore::new(root.path());
        assert!(!is_detector_downloaded(&store));

        fs::create_dir_all(store.asset_dir(&DETECTION.asset())).unwrap();
        assert!(!is_detector_downloaded(&store));

        cache_model(&store, &RECOGNITION);
        assert!(!is_detector_downloaded(&store));

        cache_model(&store, &DETECTION);
        assert!(is_detector_downloaded(&store));

        store.remove(&DETECTION.asset()).unwrap();
        assert!(!is_detector_downloaded(&store));
    }

    #[tokio::test]
    async fn cached_detector_can_be_prepared_without_recognition_models() {
        let root = tempfile::tempdir().unwrap();
        let store = AssetStore::new(root.path());
        cache_model(&store, &DETECTION);

        let paths = ensure_models(&store, false).await.unwrap();

        assert_eq!(paths.detection, DETECTION.path(&store));
        assert!(paths.classification.is_empty());
        assert!(paths.recognition.is_empty());
        for model in [&CLASSIFICATION, &RECOGNITION] {
            assert!(!store.is_downloaded(&model.asset()));
        }
    }

    #[tokio::test]
    async fn cached_full_models_can_be_prepared_after_detector_only() {
        let root = tempfile::tempdir().unwrap();
        let store = AssetStore::new(root.path());
        for model in CATALOG {
            cache_model(&store, model);
        }

        let detector_paths = ensure_models(&store, false).await.unwrap();
        let paths = ensure_models(&store, true).await.unwrap();

        assert_eq!(paths.detection, detector_paths.detection);
        assert_eq!(paths.classification, CLASSIFICATION.path(&store));
        assert_eq!(paths.recognition, RECOGNITION.path(&store));
        assert_eq!(fs::read(&paths.detection).unwrap(), b"cached model");
    }

    #[test]
    fn catalog_directories_do_not_collide_with_the_indexing_catalog() {
        let store = AssetStore::new(Path::new("cache"));
        let clip_text = crate::assets::clip_text_asset();
        let others: Vec<_> = crate::assets::indexing_assets(true, true, true)
            .iter()
            .chain(std::iter::once(&clip_text))
            .map(|asset| store.asset_dir(asset))
            .collect();
        assert!(!others.is_empty());
        for asset in model_assets() {
            let dir = store.asset_dir(&asset);
            for other in &others {
                assert_ne!(&dir, other);
                assert!(!dir.starts_with(other), "{}", dir.display());
                assert!(!other.starts_with(&dir), "{}", other.display());
            }
        }
    }
}

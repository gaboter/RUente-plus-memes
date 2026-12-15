//! Text tokenizer for the multilingual CLIP text encoder (M-CLIP).
//!
//! The encoder is a multilingual DistilBERT, so queries go through the
//! WordPiece tokenizer described by the model's `tokenizer.json`
//! (`[CLS] … [SEP]`, cased, no accent stripping).

use std::sync::{Arc, Mutex};

use once_cell::sync::Lazy;
use tokenizers::{EncodeOptions, Tokenizer};

use crate::error::{MlError, MlResult};

use super::CLIP_TEXT_MAX_TOKENS;

struct TokenizerState {
    path: String,
    tokenizer: Arc<Tokenizer>,
}

static TOKENIZER_STATE: Lazy<Mutex<Option<TokenizerState>>> = Lazy::new(|| Mutex::new(None));

fn load(path: &str) -> MlResult<Arc<Tokenizer>> {
    let mut state = match TOKENIZER_STATE.lock() {
        Ok(guard) => guard,
        Err(poisoned) => {
            let mut guard = poisoned.into_inner();
            *guard = None;
            guard
        }
    };
    if let Some(existing) = state.as_ref()
        && existing.path == path
    {
        return Ok(Arc::clone(&existing.tokenizer));
    }
    let tokenizer = Arc::new(tokenizers::from_file(path).map_err(|e| {
        MlError::Runtime(format!("failed to load clip text tokenizer {path}: {e}"))
    })?);
    *state = Some(TokenizerState {
        path: path.to_string(),
        tokenizer: Arc::clone(&tokenizer),
    });
    Ok(tokenizer)
}

/// Returns the WordPiece token ids for `text`, including `[CLS]` and `[SEP]`,
/// truncated to [`CLIP_TEXT_MAX_TOKENS`].
pub(crate) fn tokenize_clip_text(text: &str, tokenizer_path: &str) -> MlResult<Vec<i32>> {
    let tokenizer = load(tokenizer_path)?;
    let encodings = tokenizer
        .encode(text.trim(), &EncodeOptions::default())
        .wait()
        .map_err(|e| MlError::Runtime(format!("failed to tokenize clip text: {e}")))?;
    let encoding = encodings
        .first()
        .ok_or_else(|| MlError::Runtime("clip tokenizer returned no encoding".to_string()))?;
    let mut ids: Vec<i32> = encoding
        .ids()
        .iter()
        .map(|&id| i32::try_from(id))
        .collect::<Result<_, _>>()
        .map_err(|_| MlError::Runtime("clip token id out of range".to_string()))?;
    if ids.len() > CLIP_TEXT_MAX_TOKENS {
        // Keep the closing [SEP] token when truncating.
        let sep = ids[ids.len() - 1];
        ids.truncate(CLIP_TEXT_MAX_TOKENS - 1);
        ids.push(sep);
    }
    Ok(ids)
}

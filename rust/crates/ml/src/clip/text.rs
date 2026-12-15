use crate::{
    clip::tokenizer,
    error::{MlError, MlResult},
    inference::{BackendSession, NamedInput},
    models::Model,
    runtime::MlRuntimeView,
    types::ClipResult,
};

use super::{CLIP_TEXT_MAX_TOKENS, finish_embedding};

fn run_clip_text(runtime: &MlRuntimeView<'_>, token_ids: &[i32]) -> MlResult<ClipResult> {
    if token_ids.is_empty() || token_ids.len() > CLIP_TEXT_MAX_TOKENS {
        return Err(MlError::InvalidRequest(format!(
            "clip text expects 1..={CLIP_TEXT_MAX_TOKENS} tokens, got {}",
            token_ids.len()
        )));
    }
    let ids: Vec<i64> = token_ids.iter().map(|&id| i64::from(id)).collect();
    let mask = vec![1i64; ids.len()];
    let shape = [1, ids.len() as i64];

    let (shape, output) = runtime.run(Model::ClipText, |session| {
        session.run_named_f32(&[
            NamedInput::i64("input_ids", &shape, &ids),
            NamedInput::i64("attention_mask", &shape, &mask),
        ])
    })?;

    finish_embedding("CLIP text", shape, output)
}

pub(crate) fn run_clip_text_query(
    runtime: &MlRuntimeView<'_>,
    query: &str,
    tokenizer_path: &str,
) -> MlResult<ClipResult> {
    let token_ids = tokenizer::tokenize_clip_text(query, tokenizer_path)?;
    run_clip_text(runtime, &token_ids)
}

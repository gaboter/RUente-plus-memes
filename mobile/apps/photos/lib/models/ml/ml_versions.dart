import "dart:io" show Platform;

const faceMlVersion = 1;
const clipMlVersion = 2;

/// Identifies the CLIP model whose embeddings are stored on device. Whenever
/// the model changes this id must change too: on the next start the stored
/// CLIP embeddings are deleted and the gallery is re-indexed.
/// v1: MobileCLIP S2 (Ente, English only).
/// v2: M-CLIP ViT-B/32 + multilingual DistilBERT, int8 (Gallery Mem).
const clipModelId = "mclip-vit-b32-multilingual-int8-v1";
const petMlVersion = 1;

// Remote embedding flag bits are immutable. Add new bits; never reuse old ones.
const int mlIndexFlagRuntimeRust = 1 << 0;
const int mlIndexFlagCoreML = 1 << 1;
const int mlIndexFlagWebGPU = 1 << 2;

const embeddingFetchLimit = 200;
final fileDownloadMlLimit = Platform.isIOS ? 5 : 10;
const maxFileDownloadSize = 100000000;

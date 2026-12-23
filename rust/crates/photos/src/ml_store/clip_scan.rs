use std::num::NonZeroUsize;

use super::fill::decode_clip;
use super::{Error, Index, MlStore, Result};
use crate::face_clustering::dot;

const SCAN_PAGE: NonZeroUsize = NonZeroUsize::new(1000).unwrap();
const RIVAL_SHARPNESS: f64 = 60.0;

#[derive(Clone, Debug, PartialEq)]
pub struct ClipQuery {
    pub embedding: Vec<f32>,
    pub minimum_similarity: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ClipSimilarity {
    pub file_id: i64,
    pub similarity: f64,
}

impl MlStore {
    pub fn scan_clip_similarities(
        &self,
        queries: &[ClipQuery],
    ) -> Result<Vec<Vec<ClipSimilarity>>> {
        for query in queries {
            check_dimensions(&query.embedding)?;
        }
        let mut similarities = vec![Vec::new(); queries.len()];
        self.for_each_clip(|file_id, embedding| {
            for (query, matches) in queries.iter().zip(&mut similarities) {
                let similarity = dot(embedding, &query.embedding);
                if similarity >= query.minimum_similarity {
                    matches.push(ClipSimilarity {
                        file_id,
                        similarity,
                    });
                }
            }
        })?;
        for matches in &mut similarities {
            sort_best_first(matches);
        }
        Ok(similarities)
    }

    /// Files more similar to `query` than to the `alternatives` on the whole,
    /// with the lead as the similarity.
    ///
    /// A query has some similarity to every picture, and pictures such as
    /// screens with text have more of it to any query. Comparing with other
    /// descriptions cancels that out.
    pub fn scan_clip_leads(
        &self,
        query: &[f32],
        alternatives: &[Vec<f32>],
    ) -> Result<Vec<ClipSimilarity>> {
        check_dimensions(query)?;
        if alternatives.is_empty() {
            return Err(Error::InvalidArgument("no alternatives".to_owned()));
        }
        for alternative in alternatives {
            check_dimensions(alternative)?;
        }
        let mut leads = Vec::new();
        self.for_each_clip(|file_id, embedding| {
            let rivals: Vec<f64> = alternatives
                .iter()
                .map(|alternative| dot(embedding, alternative))
                .collect();
            let similarity = dot(embedding, query) - soft_maximum(&rivals);
            if similarity > 0.0 {
                leads.push(ClipSimilarity {
                    file_id,
                    similarity,
                });
            }
        })?;
        sort_best_first(&mut leads);
        Ok(leads)
    }

    fn for_each_clip(&self, mut visit: impl FnMut(i64, &[f32])) -> Result<()> {
        let mut before_file_id = None;
        loop {
            let page = self.db.get_clip_rows_before(before_file_id, SCAN_PAGE)?;
            let Some(last_row) = page.last() else {
                break;
            };
            before_file_id = Some(last_row.file_id);
            for row in page {
                let Some(embedding) = decode_clip(&row.file_id.to_string(), &row.embedding) else {
                    continue;
                };
                visit(row.file_id, &embedding);
            }
        }
        Ok(())
    }
}

fn check_dimensions(embedding: &[f32]) -> Result<()> {
    if embedding.len() == Index::Clip.dims() {
        return Ok(());
    }
    Err(Error::InvalidArgument(format!(
        "clip query has {} values, expected {}",
        embedding.len(),
        Index::Clip.dims()
    )))
}

fn sort_best_first(matches: &mut [ClipSimilarity]) {
    matches.sort_by(|first, second| second.similarity.total_cmp(&first.similarity));
}

/// Between the mean and the maximum of `values`.
fn soft_maximum(values: &[f64]) -> f64 {
    let maximum = values.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    let mean = values
        .iter()
        .map(|value| (RIVAL_SHARPNESS * (value - maximum)).exp())
        .sum::<f64>()
        / values.len() as f64;
    maximum + mean.ln() / RIVAL_SHARPNESS
}

#[cfg(test)]
mod tests {
    use ente_vecdb::SearchParams;

    use super::{ClipQuery, ClipSimilarity};
    use crate::ml_db::{CLIP_EMBEDDING_DIMENSIONS, ClipEmbedding};
    use crate::ml_store::tests::{clip, clips, one_hot, open, open_with_unusable_clip_index};
    use crate::ml_store::{Error, Index, MlStore};

    fn query(hot: usize, minimum_similarity: f64) -> ClipQuery {
        ClipQuery {
            embedding: one_hot(CLIP_EMBEDDING_DIMENSIONS, hot),
            minimum_similarity,
        }
    }

    fn matching_every_file(minimum_similarity: f64) -> ClipQuery {
        ClipQuery {
            embedding: vec![1.0; CLIP_EMBEDDING_DIMENSIONS],
            minimum_similarity,
        }
    }

    fn scoring(file_id: i64, similarity: f64) -> ClipEmbedding {
        let mut row = clip(0);
        row.file_id = file_id;
        row.embedding[0] = similarity;
        row
    }

    fn scored(file_id: i64, similarity: f64) -> ClipSimilarity {
        ClipSimilarity {
            file_id,
            similarity,
        }
    }

    fn file_ids(store: &MlStore, query: ClipQuery) -> Vec<i64> {
        store.scan_clip_similarities(&[query]).unwrap()[0]
            .iter()
            .map(|similarity| similarity.file_id)
            .collect()
    }

    #[test]
    fn scan_returns_files_at_or_above_the_threshold_best_first() {
        let (_directory, store) = open();
        store
            .db()
            .insert_clip_rows(&[
                scoring(1, 0.25),
                scoring(2, 0.75),
                scoring(3, 0.5),
                scoring(4, 0.125),
            ])
            .unwrap();

        assert_eq!(
            store.scan_clip_similarities(&[query(0, 0.25)]).unwrap(),
            [vec![scored(2, 0.75), scored(3, 0.5), scored(1, 0.25)]]
        );
    }

    #[test]
    fn each_query_keeps_its_own_threshold_and_position() {
        let (_directory, store) = open();
        store.db().insert_clip_rows(&clips([1, 2])).unwrap();

        assert_eq!(
            store
                .scan_clip_similarities(&[query(2, 0.5), query(1, 1.5), query(1, 0.5)])
                .unwrap(),
            [vec![scored(2, 1.0)], vec![], vec![scored(1, 1.0)]]
        );
    }

    #[test]
    fn scan_reads_every_page_exactly_once() {
        let (_directory, store) = open();
        store.db().insert_clip_rows(&clips(1..=2500)).unwrap();

        assert_eq!(
            file_ids(&store, matching_every_file(0.0)),
            (1..=2500).rev().collect::<Vec<_>>()
        );
    }

    #[test]
    fn scan_answers_while_the_clip_index_is_unusable() {
        let (_directory, store) = open_with_unusable_clip_index();
        store.db().insert_clip_rows(&clips([1])).unwrap();

        assert!(matches!(
            store.search(
                Index::Clip,
                &query(1, 0.5).embedding,
                &SearchParams::default()
            ),
            Err(Error::Index(_))
        ));
        assert_eq!(file_ids(&store, query(1, 0.5)), [1]);
    }

    #[test]
    fn scan_skips_the_rows_the_index_rejects() {
        let (_directory, store) = open();
        let mut rows = clips([1, 2, 3, 4]);
        rows[1].embedding[0] = f64::INFINITY;
        rows[2].embedding.pop();
        rows[3].embedding.clear();
        store.db().insert_clip_rows(&rows).unwrap();

        assert_eq!(file_ids(&store, matching_every_file(0.0)), [1]);
    }

    #[test]
    fn scan_rejects_queries_of_the_wrong_length() {
        let (_directory, store) = open();
        let mut short = query(0, 0.0);
        short.embedding.pop();

        assert!(matches!(
            store.scan_clip_similarities(&[query(0, 0.0), short]),
            Err(Error::InvalidArgument(_))
        ));
    }

    #[test]
    fn an_empty_table_gives_each_query_an_empty_result() {
        let (_directory, store) = open();

        assert_eq!(
            store
                .scan_clip_similarities(&[query(0, 0.0), query(1, 0.0)])
                .unwrap(),
            [vec![], vec![]]
        );
    }

    #[test]
    fn leads_keep_files_closer_to_the_query_than_to_the_alternatives() {
        let (_directory, store) = open();
        let mut rows = vec![scoring(1, 0.5), scoring(2, 0.75), scoring(3, 0.5)];
        rows[1].embedding[1] = 0.5;
        rows[2].embedding[1] = 0.75;
        store.db().insert_clip_rows(&rows).unwrap();
        let axis = |hot| one_hot(CLIP_EMBEDDING_DIMENSIONS, hot);

        let leads = store.scan_clip_leads(&axis(0), &[axis(1)]).unwrap();

        assert_eq!(leads, [scored(1, 0.5), scored(2, 0.25)]);
        assert!(store.scan_clip_leads(&axis(0), &[]).is_err());
        assert!(store.scan_clip_leads(&[1.0], &[axis(1)]).is_err());
    }

    #[test]
    fn soft_maximum_is_between_the_mean_and_the_maximum() {
        assert!((super::soft_maximum(&[0.2, 0.2]) - 0.2).abs() < 1e-9);
        let value = super::soft_maximum(&[0.1, 0.3]);
        assert!(value > 0.2 && value < 0.3);
    }
}

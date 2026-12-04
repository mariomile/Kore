-- EmbeddingGemma's truncated 256-dimension vectors replace all-MiniLM-L6-v2's
-- 384-dimension ones. vec0 has a fixed width and no ALTER TABLE, and the old
-- vectors mean nothing to the new model, so empty `embedding_chunks` and
-- recreate `embedding_vectors`. The embedding sync re-embeds every note.

DELETE FROM embedding_chunks;
DROP TABLE embedding_vectors;
CREATE VIRTUAL TABLE embedding_vectors USING vec0(embedding float[256] distance_metric=cosine);

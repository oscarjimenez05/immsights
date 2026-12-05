-- Part A: Storage share breakdown
WITH asset_ocr_summary AS (
    SELECT
        asset_id,
        COUNT(*) AS entity_count,
        SUM(LENGTH(COALESCE(raw_snippet, ''))) AS total_ocr_chars
    FROM asset_ocr_mentions
    GROUP BY asset_id
),
classified AS (
    SELECT
        a.asset_id,
        a.original_file_name,
        a.file_size_bytes,
        CASE
            WHEN a.original_file_name ILIKE '%screenshot%'
              OR a.original_file_name ILIKE '%screen_shot%'
              OR EXISTS (
                  SELECT 1
                  FROM asset_tags atg
                  JOIN tags t ON atg.tag_id = t.tag_id
                  WHERE atg.asset_id = a.asset_id
                    AND t.tag_name ILIKE ANY(ARRAY['%screenshot%', '%meme%'])
              )
                THEN 'Confirmed Screenshot / Meme'
            WHEN a.camera_id IS NULL
              AND a.focal_length_mm IS NULL
              AND a.mime_type IN ('image/png', 'image/webp', 'image/jpeg')
              AND COALESCE(o.total_ocr_chars, 0) >= 30
                THEN 'Likely Text Meme / Saved Graphic'
            ELSE 'Intentional Media'
        END AS media_class
    FROM assets a
    LEFT JOIN asset_ocr_summary o ON a.asset_id = o.asset_id
)
SELECT
    media_class,
    COUNT(*) AS asset_count,
    ROUND(SUM(file_size_bytes) / POWER(1024.0, 3), 3) AS total_gb,
    ROUND(
        100.0 * SUM(file_size_bytes) / NULLIF(SUM(SUM(file_size_bytes)) OVER (), 0),
        2
    ) AS pct_of_total_storage
FROM classified
GROUP BY media_class
ORDER BY total_gb DESC;

-- Part B: Top non-favorite, non-memory cleanup candidates to inspect safely
SELECT
    a.asset_id,
    a.original_file_name,
    a.mime_type,
    ROUND(a.file_size_bytes / POWER(1024.0, 2), 2) AS size_mb,
    a.captured_at::DATE AS captured_date,
    COUNT(m.ocr_entity_id) AS ocr_entities_detected
FROM assets a
LEFT JOIN asset_ocr_mentions m ON a.asset_id = m.asset_id
WHERE a.is_favorite = FALSE
  AND a.camera_id IS NULL
  AND NOT EXISTS (SELECT 1 FROM memory_assets ma WHERE ma.asset_id = a.asset_id)
  AND (
      a.original_file_name ILIKE '%screenshot%'
      OR (a.mime_type = 'image/png' AND m.asset_id IS NOT NULL)
  )
GROUP BY a.asset_id
ORDER BY a.file_size_bytes DESC
LIMIT 50;
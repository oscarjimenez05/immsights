WITH weather_bucketed AS (
    SELECT
        c.device_category,
        CASE
            WHEN w.is_golden_hour THEN 'Golden Hour'
            WHEN w.precipitation_mm > 0
              OR w.condition_label ILIKE ANY(ARRAY['%rain%', '%drizzle%', '%snow%', '%shower%', '%storm%'])
                THEN 'Rainy / Precipitation'
            WHEN w.condition_label ILIKE ANY(ARRAY['%overcast%', '%cloud%', '%fog%'])
                THEN 'Overcast / Cloudy'
            ELSE 'Clear / Fair'
        END AS weather_condition,
        a.iso,
        a.f_number,
        a.exposure_time_sec,
        a.is_favorite
    FROM assets a
    JOIN weather_observations w ON a.weather_id = w.weather_id
    JOIN cameras c ON a.camera_id = c.camera_id
    WHERE c.device_category IN ('Smartphone', 'Dedicated Camera')
)
SELECT
    device_category,
    weather_condition,
    COUNT(*) AS shot_count,
    ROUND(AVG(iso), 0) AS avg_iso,
    ROUND(AVG(f_number), 2) AS avg_f_number,
    ROUND(AVG(exposure_time_sec), 5) AS avg_exposure_sec,
    ROUND(100.0 * AVG(is_favorite::INT), 2) AS favorite_rate_pct
FROM weather_bucketed
GROUP BY device_category, weather_condition
ORDER BY device_category, favorite_rate_pct DESC;
# ImmSights: Relational Analytics for Immich

A self-contained PostgreSQL 17 relational analytics engine with a Python ETL pipeline built on self-hosted **Immich (v3.4.2)**. ImmSights creates a read-only, single-tenant snapshot of your photo library, enriches it with external geospatial, historical weather, and NLP/OCR metadata, then loads it into a normalized **15-table (3NF/BCNF)** analytics database for answering deep cross-domain questions that standard Immich cannot address.

---

## Project Artifacts

* **Academic Poster:** [View Poster PDF](./docs/poster.pdf)
* **Entity-Relationship Diagram:** [immich_analytics_erd](./docs/immich_analytics_erd.png)
* **System Architecture Diagram:** [system_architecture](./docs/system_architecture.png)

---

## System Architecture

![System Architecture Diagram](docs/system_architecture.png)

1. **Source (Home NAS):** Execute read-only `SELECT` queries through the Tailscale VPN against the production Immich PostgreSQL database using a dedicated `analytics_reader` role.
2. **Python ETL & Enrichment (`psycopg 3` + `httpx` + `spaCy`):**
* **Core Normalization:** Removes duplicate camera makes and models, categorizes device types, identifies stacks (`MOBILE_EDIT`, `RAW_PLUS_JPEG`, `BURST`, `MANUAL`), and calculates foreground face ratios.
* **Geospatial & Trip Clustering:** Resolves coordinates using OpenStreetMap Nominatim (POIs) and Open-Meteo Geocoding (city populations), calculates the Haversine distance from home, and groups consecutive away-from-home photos into trips.
* **Historical Weather:** Uses the free Open-Meteo Archive API with a deduplicated space-time grid (`0.05°` × hourly) to add temperature, precipitation, weather conditions, and Golden Hour flags.
* **OCR Entity Extraction:** Applies Regex and `spaCy` NER to Immich's raw OCR text to identify merchants, financial totals, book ISBNs, and street/event markers.
* **Local Caching (`.cache/`):** Eliminates duplicate external API requests and stores responses, allowing later runs to finish within seconds.
3. **Target Analytics DB (Local Docker):** Runs an isolated PostgreSQL 17 container that enforces strict foreign keys, `CHECK` constraints, and B-Tree, Partial, and GIN (`pg_trgm`) indexes.

---

## Database Schema (15 Tables — 3NF / BCNF)

![Entity-Relationship Diagram](docs/immich_analytics_erd.png)

| Layer | Tables | Cardinality / Role |
| :--- | :--- | :--- |
| **Dimensions (6)** | `cameras`, `stacks`, `cities`, `places`, `trips`, `weather_observations` | $1:N$ normalized metadata and external enrichments |
| **Central Fact (1)** | `assets` | Core media specifications, EXIF optics, GPS, and timestamps |
| **Target Entities (4)** | `people`, `memories`, `tags`, `ocr_entities` | Social, semantic, and text-extracted entities |
| **M:N Junctions (4)** | `faces`, `memory_assets`, `asset_tags`, `asset_ocr_mentions` | Composite keys and junction attributes |

---

## Repository Structure

```text
Immich-data-analytics/
├── .env.example                 # Template for environment variables
├── docker-compose.yml           # Local PostgreSQL 17 analytics container
├── requirements.txt             # Python dependencies
├── backups/                     # Local database backups (gitignored)
├── docs/                   # Diagrams, ERDs, and Poster PDF
│   ├── immich_analytics_erd.png
│   ├── system_architecture.png
│   └── poster.pdf               
├── src/
│   ├── etl/
│   │   ├── config.py            # Environment and URI loader
│   │   ├── db.py                # psycopg3 connections for source and target
│   │   ├── extract.py           # Read-only, user-scoped Immich extractor
│   │   ├── load.py              # Idempotent loader for 15 tables
│   │   ├── run.py               # Master CLI orchestrator with Rich progress
│   │   └── enrich/              # Modular enrichment (core, geo_trips, weather, ocr)
│   ├── schema/
│   │   ├── tables.ddl           # PostgreSQL DDL for 15 tables
│   │   └── 02_indexes.sql       # B-Tree, composite, partial, and GIN indexes
│   └── queries/                 # Numbered analytical SQL queries (01–13)
└── tests/                       # Unit and live integration tests using pytest
```

---

## Prerequisites

* **Docker Desktop** (to run the local target PostgreSQL 17 container)
* **Python 3.11+**
* **Network access** to your Immich PostgreSQL instance (for example, through Tailscale or the local LAN)
* **No API keys are required**. Open-Meteo and OpenStreetMap Nominatim are free for non-commercial use (Nominatim only requires a custom `OSM_USER_AGENT` header).

---

## Quickstart & Complete Setup

### 1. Create a Read-Only Role in the Source Immich Postgres Database

To prevent accidental writes to your production Immich library, open a bash terminal inside the `immich_postgres` container on your NAS and create a dedicated read-only role:

```bash
# Verify your Immich DB user and database name (typically postgres / Immich)
env | grep -E "POSTGRES_(USER|DB)"

# Create the read-only analytics role
psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "
CREATE ROLE analytics_reader WITH LOGIN PASSWORD 'your_strong_readonly_password';
GRANT CONNECT ON DATABASE $POSTGRES_DB TO analytics_reader;
GRANT USAGE ON SCHEMA public TO analytics_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO analytics_reader;
"
```

> **Note:** Make sure your Immich Postgres port can be accessed from your machine (for example, mapped to host port `5433`/`5434` over Tailscale or connected through an SSH tunnel).

### 2. Clone and Configure the Environment

Copy the sample environment file, then enter your actual credentials, `IMMICH_OWNER_EMAIL` (to isolate your personal account), home coordinates, and OSM User-Agent:

```bash
cp .env.example .env
```

### 3. Install Python Dependencies

Set up a virtual environment, install the required packages, and download the lightweight `spaCy` English NER model:

```powershell
Python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
pip install -e . --no-deps
Python -m spacy download en_core_web_sm
```

### 4. Start the Target Database and Apply the Schema

From the project root, start the local PostgreSQL 17 container and then apply the 15-table DDL:

```powershell
docker compose up -d
```

```powershell
Get-Content src\schema\tables.ddl | docker exec -i immich_course_db psql -U course_admin -d immich_analytics
```

*(Optional)* Confirm that all 15 tables were created:

```powershell
docker exec -it immich_course_db psql -U course_admin -d immich_analytics -c "\dt"
```

### 5. Execute the ETL & Enrichment Pipeline

First run a rapid core-only migration to confirm connectivity (~5–15 seconds; external APIs are skipped):

```powershell
Python -m etl.run --skip-external
```

Execute the complete migration with every external augmentation (OSM Nominatim places, Open-Meteo city populations, trip clustering, historical weather, and `spaCy` OCR):

```powershell
Python -m etl.run
```

> **Incremental Re-Runs:** Running `Python -m etl.run` again safely processes new Immich uploads while reusing `.cache/` for locations and weather grids fetched previously.

### 6. Run Analytical Queries

Run any query from `src/queries/` directly against the local container:

```powershell
Get-Content .\src\queries\01_inner_circle.sql | docker exec -i immich_course_db psql -U course_admin -d immich_analytics
```

---

## Database Maintenance

### Back Up Target Database

Create a plain-text `.sql` backup with a timestamp in `./backups/`:

```powershell
New-Item -ItemType Directory -Force -Path backups | Out-Null
docker exec immich_course_db pg_dump -U course_admin -d immich_analytics -Fp -f /tmp/immich_analytics.sql
docker cp immich_course_db:/tmp/immich_analytics.sql ".\backups\immich_analytics_backup_$(Get-Date -Format 'yyyyMMdd_HHmmss').sql"
docker exec immich_course_db rm /tmp/immich_analytics.sql
```

### Restore From Backup

```powershell
Get-Content .\backups\immich_analytics_backup_YYYYMMDD_HHMMSS.sql | docker exec -i immich_course_db psql -U course_admin -d immich_analytics
```

### Wipe & Reset Local Database

Because PostgreSQL data remains in a named Docker volume (`pgdata`), use `-v` to delete the volume and begin again:

```powershell
docker compose down -v
docker compose up -d
Get-Content src\schema\tables.ddl | docker exec -i immich_course_db psql -U course_admin -d immich_analytics
```

---

## Running Tests

```powershell
# Execute unit tests
pytest

# Run live integration tests (requires a Tailscale connection and a running Docker container)
pytest -m live -v
```
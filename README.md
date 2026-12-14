# WTM-System – ewidencja czasu pracy

Projekt z przedmiotu „Projektowanie baz danych”: relacyjna baza danych systemu zarządzania czasem pracy pracowników (PostgreSQL 17, baza `ewidencja_czasu_pracy`, schemat `work_time`, 24 tabele) oraz generator danych testowych w Pythonie.

## Struktura repozytorium

| Ścieżka | Zawartość |
|---|---|
| `docs/` | dokumentacja projektu: rozdziały 1–5 (`project_chapters_1-5.pdf`), rozdziały 6–8 (`project_chapters_6-8.docx` i `.pdf`), diagram relacji (`relational_diagram.png`), wymagania prowadzącego (`course_requirements.pdf`), zajęcia 8: modyfikacja i scenariusz prezentacji (`Zajecia_8_*.md`), diagram ER po modyfikacji (`Zajecia_8_diagram_ER.png`) i źródła diagramów (`diagrams/`), zajęcia 9: aktualizacja raportów i weryfikacja danych (`Zajecia_9_Raporty_i_weryfikacja.md`) |
| `sql/` | schemat bazy, testy więzów integralności, raporty i funkcje wyszukiwania ([opis](sql/REPORTS.md)), indeksy i analiza `EXPLAIN` ([opis](sql/EXPLAIN.md)), migracja starszej wersji schematu |
| `sql/archive/` | schemat i testy sprzed rozdziału 8 – punkt wyjścia dla migracji |
| `generator/` | generator danych (SQLAlchemy + Faker) i testy poprawności danych – [opis](generator/README.md) |
| `compose.yaml`, `.env.example` | PostgreSQL w Dockerze |

## Szybki start

Potrzebny jest Docker z Compose. Lokalny klient `psql` nie jest wymagany – poniższe polecenia uruchamiają go w kontenerze.

1. Skopiuj `.env.example` do `.env` i ustaw w nim hasło:
   ```bash
   cp .env.example .env
   ```
2. Uruchom bazę (nasłuchuje tylko na `127.0.0.1:55432`):
   ```bash
   docker compose up -d --wait
   ```
3. Utwórz schemat:
   ```bash
   docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U projektowaniebazdanych -d ewidencja_czasu_pracy < sql/01_schema.sql
   ```
   Następnie wprowadź modyfikację z zajęć 8 – to samo polecenie z plikiem `sql/06_modification_migration.sql`. Generator zakłada schemat już po tej migracji.
4. Opcjonalnie sprawdź więzy integralności – to samo polecenie z plikiem `sql/02_integrity_tests.sql`. Każdy test wypisuje `NOTICE:  OK: …`, a dane testowe są na końcu wycofywane.
5. Wypełnij bazę danymi – zob. [generator/README.md](generator/README.md).
6. Uruchom raporty i funkcje wyszukiwania – to samo polecenie co w kroku 3, z plikiem `sql/03_reports.sql` (opis 24 zapytań: [sql/REPORTS.md](sql/REPORTS.md)).
7. Dodaj indeksy wydajnościowe – to samo polecenie z plikiem `sql/04_indexes.sql`. Plany zapytań przed dodaniem indeksów i po nim pokazuje `sql/05_explain.sql`; kolejność uruchamiania i analiza: [sql/EXPLAIN.md](sql/EXPLAIN.md).

Z lokalnym klientem `psql` zamiast `docker compose exec`:

```bash
psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 55432 -U projektowaniebazdanych -d ewidencja_czasu_pracy -f sql/01_schema.sql
```

Schemat tworzy się na pustej bazie. Aby utworzyć go od nowa, najpierw usuń stary (to usuwa wszystkie dane):

```sql
DROP SCHEMA IF EXISTS work_time CASCADE;
```

## Skrypty SQL

| Plik | Kiedy uruchamiać |
|---|---|
| `sql/01_schema.sql` | na pustej bazie – pełny schemat z kluczami, ograniczeniami `CHECK` i akcjami referencyjnymi |
| `sql/02_integrity_tests.sql` | po `01_schema.sql` albo po migracji – testy `CHECK`, kluczy obcych i kaskad w transakcji zakończonej `ROLLBACK`. Wymaga `psql` (używa `\set` i `\echo`); w pgAdmin pomiń linie zaczynające się od `\` |
| `sql/03_reports.sql` | po wypełnieniu bazy generatorem – 24 raporty i funkcje wyszukiwania (zajęcia 5), tylko `SELECT`. Opis w [`sql/REPORTS.md`](sql/REPORTS.md). W pgAdmin pomiń linie zaczynające się od `\` |
| `sql/04_indexes.sql` | po wypełnieniu bazy generatorem – 9 indeksów wydajnościowych (zajęcia 6). Można uruchamiać wielokrotnie (`IF NOT EXISTS`); generator czyści tabele przez `TRUNCATE`, więc indeksy zostają |
| `sql/05_explain.sql` | przed `04_indexes.sql` i po nim – `EXPLAIN (ANALYZE, BUFFERS)` wybranych raportów i statystyki użycia indeksów. Opis i wyniki w [`sql/EXPLAIN.md`](sql/EXPLAIN.md). W pgAdmin pomiń linie zaczynające się od `\` |
| `sql/06_modification_migration.sql` | zajęcia 8, po `01_schema.sql`, na pustej bazie albo z danymi: migracja „dostępność w ramach umowy + limit nadgodzin” (przypisanie deklaracji do umów, `EXCLUDE`, triggery). Z `-v dry_run=1` kończy się `ROLLBACK`. Uruchamia się raz; drugi raz odmówi. Opis: [`docs/Zajecia_8_Modyfikacja_faza_logiczna.md`](docs/Zajecia_8_Modyfikacja_faza_logiczna.md), sekcja 6 |
| `sql/07_modification_tests.sql` | po `06_modification_migration.sql`: wyniki migracji i 18 testów więzów w transakcji zakończonej `ROLLBACK`. Wymaga `psql` |
| `sql/08_data_verification.sql` | zajęcia 9, po `06_modification_migration.sql`: 7 sprawdzeń spójności danych (wynik OK/FAIL) i uzgodnienie deklaracji z wpisami Audit z migracji. Tylko `SELECT`, wymaga `psql`. Opis: [`docs/Zajecia_9_Raporty_i_weryfikacja.md`](docs/Zajecia_9_Raporty_i_weryfikacja.md) |
| `sql/migrate_integrity_constraints.sql` | tylko na bazie utworzonej z `sql/archive/schema_before_migration.sql` – dodaje akcje referencyjne bez utraty danych. Na bazie z `01_schema.sql` nie jest potrzebna |
| `sql/archive/` | `schema_before_migration.sql` i `tests_before_migration.sql` – stan sprzed rozdziału 8 |

Schemat z `01_schema.sql` ma 24 tabele, 31 kluczy obcych i 16 ograniczeń `CHECK`. Akcje referencyjne: 6 × `ON DELETE CASCADE` (tabele łącznikowe), 1 × `ON DELETE SET NULL` (`Employee.manager_id`), 3 × `ON DELETE RESTRICT` (dane historyczne pracownika); pozostałe klucze obce mają domyślne `NO ACTION`. Migracja z zajęć 8 (`06_modification_migration.sql`) dodaje 2 ograniczenia `CHECK`, 1 `EXCLUDE`, 4 triggery ograniczeń i czwarty `ON DELETE RESTRICT` (`Availability.contract_id`, zamiast klucza do pracownika).

## Nazwy plików w dokumentacji

Dokumentacja w `docs/` powstała przed uporządkowaniem repozytorium i używa dawnych nazw plików:

| W dokumentacji | W repozytorium |
|---|---|
| `Bazy projekt-2.pdf` | `docs/project_chapters_1-5.pdf` |
| `baza_postgresql_z_integralnoscia.sql` | `sql/01_schema.sql` |
| `04_testy_wiezow_integralnosci.sql` | `sql/02_integrity_tests.sql` |
| `03_migracja_wiezow_integralnosci.sql` | `sql/migrate_integrity_constraints.sql` |
| `01_schema_postgresql.sql`, `baza_postgresql.sql` | `sql/archive/schema_before_migration.sql` |
| `02_weryfikacja_i_testy.sql` | `sql/archive/tests_before_migration.sql` |

Polecenia z rozdziału 7 zakładają lokalnego użytkownika `postgres`. W kontenerze z `compose.yaml` użytkownikiem jest `projektowaniebazdanych` – zob. „Szybki start”.

Rozdział 6 wymienia `CREATE INDEX` wśród instrukcji DDL. Indeksy wydajnościowe nie należą do schematu: są w `sql/04_indexes.sql` (zajęcia 6) i zakłada się je po wypełnieniu bazy danymi. W schemacie został tylko unikalny indeks częściowy `uq_schedule_one_published_version`, który jest regułą integralności.

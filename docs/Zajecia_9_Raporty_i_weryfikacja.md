# Zajęcia 9 — Faza logiczna
## Skrypt ALTER, aktualizacja raportów i weryfikacja danych

System ewidencji czasu pracy pracowników, PostgreSQL 17, schemat `work_time`. Modyfikacja z zajęć 8: deklaracja dostępności wskazuje umowę zamiast pracownika, a umowa i aneks mają roczny limit nadgodzin ([Zajecia_8_Modyfikacja_faza_logiczna.md](Zajecia_8_Modyfikacja_faza_logiczna.md)).

> **Wersja z gałęzi `main`.** Opisuje to, co jest na tej gałęzi. Gałąź `zajecia-9` ma wersję rozszerzoną: raport nadgodzin F37 (raport 19), limit nadgodzin w raporcie 3 i osobny skrypt weryfikacji danych `sql/08_data_verification.sql`.

| Wymaganie zajęć 9 | Realizacja w tej wersji |
|---|---|
| 1. Skrypt SQL DDL z `ALTER`, który przekształca strukturę sprzed modyfikacji w nową | `sql/06_modification_migration.sql`, pokazany na zajęciach 8 (sekcja 1) |
| 2a. Aktualizacja raportów i funkcji wyszukiwania | `sql/03_reports copy.sql`: raport 8 i raport deklaracji na 30 dni (sekcja 2) |
| 2b. Weryfikacja poprawności i spójności danych | weryfikacja wbudowana w migrację, `sql/07_modification_tests.sql` i `generator/check_data.sql` (sekcja 3) |

---

## 1. Skrypt DDL z ALTER

Skrypt `sql/06_modification_migration.sql` przekształca bazę utworzoną z `01_schema.sql`, pustą albo z danymi, w strukturę z zajęć 8. Instrukcje zmieniające strukturę:

| Krok | Instrukcja | Po co |
|---|---|---|
| 2 | `ALTER TABLE "Contract" ADD COLUMN "overtime_limit_hours" SMALLINT, ADD CONSTRAINT "ck_contract_overtime_limit" CHECK (…)` | limit nadgodzin umowy (F15), NULL = umowa nie przewiduje nadgodzin |
| 2 | `ALTER TABLE "Annex" ADD COLUMN "overtime_limit_hours" SMALLINT, ADD CONSTRAINT "ck_annex_overtime_limit" CHECK (…)` | aneks zawiera pełny zestaw warunków, więc też limit |
| 3 | `ALTER TABLE "Availability" ADD COLUMN "contract_id" INTEGER` | nowa kolumna, na razie bez `NOT NULL`, bo istniejące wiersze nie mają jeszcze wartości |
| 4 | `ALTER TABLE "Availability" DROP COLUMN "employee_id", ALTER COLUMN "contract_id" SET NOT NULL, ADD CONSTRAINT "fk_availability_contract" FOREIGN KEY … ON DELETE RESTRICT, ADD CONSTRAINT "ex_availability_no_overlap" EXCLUDE USING gist (…)` | docelowa struktura deklaracji |

Do tego `CREATE EXTENSION btree_gist`, trzy funkcje (`contract_effective_end` i dwie funkcje triggerów) oraz cztery `CREATE CONSTRAINT TRIGGER`.

**Dlaczego taka kolejność.** Kolumny `NOT NULL` nie da się dodać do tabeli, która ma już wiersze. Dlatego najpierw dodajemy `contract_id` bez tego ograniczenia, potem `UPDATE` wpisuje do każdej deklaracji umowę obowiązującą w jej okresie. Deklaracje bez pasującej umowy zapisujemy w Audit i usuwamy. Dopiero wtedy `SET NOT NULL`, klucz obcy i `EXCLUDE` sprawdzają wszystkie wiersze. Kolumnę `employee_id` usuwamy na końcu, bo do tego momentu jest potrzebna przy przypisywaniu umów.

**Bezpieczeństwo.** PostgreSQL wykonuje DDL w transakcji, więc błąd w dowolnym kroku cofa całą migrację, również `ALTER TABLE`. Skrypt odmawia drugiego uruchomienia, gdy `Availability.employee_id` już nie istnieje. Z parametrem `-v dry_run=1` wykonuje wszystko i kończy się `ROLLBACK`. Szczegóły i wyniki migracji: sekcja 6 dokumentu z zajęć 8.

---

## 2. Aktualizacja raportów

Plik `sql/03_reports copy.sql` ma 23 zapytania. Przejrzeliśmy je pod kątem usuniętej kolumny `Availability.employee_id`. Raporty, które jej używały, przestałyby działać po migracji.

| Raport | Czy dotyczy go zmiana | Co zmieniono |
|---|---|---|
| 8 – czy pracownika można przydzielić | tak, czyta deklaracje dostępności | deklaracje szukane przez `Availability ⋈ Contract` (pracownika wyznacza umowa). Koniec umowy liczony funkcją `contract_effective_end`, czyli z uwzględnieniem aneksu. To naprawiło błąd: wcześniej pracownik z umową skróconą aneksem był pokazywany jako dostępny |
| deklaracje na najbliższe 30 dni | tak, czyta deklaracje dostępności | `DISTINCT c.employee_id` po złączeniu deklaracji z umową |
| pozostałe 21 | nie | nie czytają `Availability`. Z `Contract` i `Annex` biorą tylko kolumny, których migracja nie zmieniła, i nie używają `SELECT *`, więc nowa kolumna niczego w nich nie psuje |

Te same zmiany objęły kopię zapytania 8 w `sql/05_explain.sql`, kontrolę kolizji przydziałów z niedostępnością w `generator/check_data.sql` oraz indeksy: `ix_availability_employee` zniknął razem z kolumną (`sql/04_indexes.sql`).

Raport nadgodzin F37, zapowiedziany w sekcji 6.4 dokumentu z zajęć 8, nie wchodzi w tę wersję. Jest na gałęzi `zajecia-9`.

---

## 3. Weryfikacja poprawności i spójności danych

Triggery z zajęć 8 pilnują tylko nowych zmian. Dane, które już były w bazie, sprawdzamy osobno, na trzech poziomach. Wyniki pochodzą z bazy po migracji (dane z generatora, stan z 14 grudnia 2026 r.).

### 3.1. Weryfikacja wbudowana w migrację

Krok 5 skryptu `06_modification_migration.sql` sprawdza zmigrowane wiersze tymi samymi regułami co triggery. Ponowne uruchomienie tych zapytań na obecnej bazie daje to samo co w dniu migracji:

| Sprawdzenie | Reguła | Wynik |
|---|---|---|
| `outside_contract` | F24: deklaracja mieści się w okresie umowy (koniec z aneksu) | 0 |
| `contradictions` | F24: brak „dostępny” i „niedostępny” w tym samym czasie w dwóch umowach jednej osoby | 0 |
| `employment_without_limit` | F15: umowa o pracę ma limit nadgodzin | 0 |

Uzgodnienie: 8478 deklaracji w bazie + 230 usuniętych i zapisanych w Audit = 8708, czyli tyle, ile było przed migracją.

### 3.2. `sql/07_modification_tests.sql`

- Sekcja 1 wypisuje nowe więzy z katalogu `pg_constraint`: 2 CHECK na limit, FK `fk_availability_contract`, `EXCLUDE` i 4 constraint triggery.
- Sekcja 2 pokazuje zmigrowane deklaracje według typu umowy i źródła warunków (umowa albo aneks). Razem to 8478 deklaracji: 7722 w umowach o pracę z limitem 150 h i 756 w umowach zlecenia bez limitu.
- Sekcja 2 potwierdza też 230 wpisów migracji w Audit.
- Sekcja 4 to 18 testów więzów na danych testowych w transakcji zakończonej `ROLLBACK`. Wszystkie dają `OK`.

### 3.3. `generator/check_data.sql`

21 testów spójności danych z generatora, w 22 zapytaniach. Każde zapytanie szuka błędnych wierszy, np. przydziałów w czasie zadeklarowanej niedostępności (po migracji szukanych przez umowę), przydziałów poza umową, nakładających się umów, aneksów poza okresem umowy czy rejestracji bez przydziału. Wynik: 22 × `(0 rows)`.

Cały plik raportów (23 zapytania) wykonuje się na bazie po migracji bez błędów.

---

## 4. Koszt złączenia z Contract (EXPLAIN zapytania 8)

Na zajęciach 8 zapowiedzieliśmy pomiar kosztu dodatkowego złączenia. Porównujemy `sql/explain/after.txt` (zajęcia 6: indeksy, schemat przed migracją) z wynikiem `sql/05_explain.sql` uruchomionego 14 grudnia 2026 r. na bazie po migracji.

Podzapytanie „czy pracownik zadeklarował niedostępność” (SubPlan 7):

| | Przed migracją | Po migracji |
|---|---|---|
| dostęp | `Bitmap Index Scan on ix_availability_employee` | `Index Scan using ix_contract_employee_start` (3 umowy na pracownika), potem `Bitmap Index Scan on ex_availability_no_overlap` dla każdej umowy |
| czas jednego wykonania | 0,003 ms | 0,013 ms |
| bufory (37 pracowników) | 101 | 338 |

Złączenie z Contract zwiększa pracę podzapytania ok. 3-krotnie, ale w liczbach bezwzględnych to mniej niż 1 ms na cały raport. Całe zapytanie trwało 14,4 ms przed migracją i 10,9 ms po niej, przy podobnej liczbie buforów (11 332 → 12 075). Różnica czasu wynika z innej daty sprawdzenia i szumu pomiaru, a nie ze zmiany schematu. Osobny indeks po `Availability.contract_id` nie jest potrzebny, bo obsługuje to indeks GiST ograniczenia `EXCLUDE`, którego pierwszą kolumną jest `contract_id`.

---

## 5. Jak pokazać na zajęciach

1. Przypomnienie: skrypt `ALTER` pokazaliśmy tydzień temu (sekcja 1), dziś raporty i weryfikacja.
2. DBeaver, `sql/03_reports copy.sql`: tabela z sekcji 2, czyli które raporty zmieniono i dlaczego. Uruchomić raport 8 i raport deklaracji na 30 dni (`Ctrl+Enter`) i pokazać złączenie `Availability ⋈ Contract`.
3. Przycisk **Zaj8: testy więzów** w VS Code: sekcje 1–2 (nowe więzy, zmigrowane deklaracje według umowy i aneksu, 230 wpisów w Audit), potem 18 × `OK`.
4. `generator/check_data.sql`: 22 × `(0 rows)`. Omówić 2–3 testy, np. kolizję przydziału z niedostępnością przez umowę.
5. Jeśli padnie pytanie o wydajność: koszt złączenia w raporcie 8 (sekcja 4).

# Zajęcia 9 — Faza logiczna
## Skrypt ALTER, aktualizacja raportów i weryfikacja danych

System ewidencji czasu pracy pracowników, PostgreSQL 17, schemat `work_time`. Modyfikacja z zajęć 8: deklaracja dostępności wskazuje umowę zamiast pracownika, a umowa i aneks mają roczny limit nadgodzin ([Zajecia_8_Modyfikacja_faza_logiczna.md](Zajecia_8_Modyfikacja_faza_logiczna.md)).

| Wymaganie zajęć 9 | Realizacja |
|---|---|
| 1. Skrypt SQL DDL z `ALTER`, który przekształca strukturę sprzed modyfikacji w nową | `sql/06_modification_migration.sql`, pokazany na zajęciach 8 (sekcja 1) |
| 2a. Aktualizacja raportów i funkcji wyszukiwania | `sql/03_reports copy.sql`: raporty 3, 8, deklaracje na 30 dni i nowy raport 19 (sekcja 2) |
| 2b. Weryfikacja poprawności i spójności danych | `sql/08_data_verification.sql` i ręczne sprawdzenie raportu 19 (sekcja 3) |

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

Plik `sql/03_reports copy.sql` ma teraz 24 zapytania. Przejrzeliśmy je pod kątem dwóch zmian: usuniętej kolumny `Availability.employee_id` i nowego limitu nadgodzin.

| Raport | Czy dotyczy go zmiana | Co zmieniono |
|---|---|---|
| 8 – czy pracownika można przydzielić | tak, czyta deklaracje dostępności | (zajęcia 8) deklaracje szukane przez `Availability ⋈ Contract`. Koniec umowy liczony funkcją `contract_effective_end`, czyli z uwzględnieniem aneksu |
| deklaracje na najbliższe 30 dni | tak, czyta deklaracje dostępności | (zajęcia 8) `DISTINCT c.employee_id` po złączeniu z umową |
| 3 – warunki zatrudnienia w dniu | tak, limit jest nowym warunkiem umowy (F15) | (zajęcia 9) kolumna `overtime_limit_hours` z umowy albo z obowiązującego aneksu |
| **19 – przekroczenia normy i limit nadgodzin** | nowe wymaganie F37 | (zajęcia 9) nowy raport, sekcja 2.1 |
| pozostałe 20 | nie | nie czytają `Availability`. Z `Contract` i `Annex` biorą tylko kolumny, których migracja nie zmieniła, i nie używają `SELECT *`, więc nowa kolumna niczego w nich nie psuje |

W raporcie 3 limit wybiera `CASE WHEN an.annex_id IS NULL THEN … ELSE … END`, a nie `COALESCE`. NULL w aneksie oznacza „brak nadgodzin”. `COALESCE` zastąpiłby go limitem z umowy, co byłoby błędem.

### 2.1. Raport 19: przekroczenia normy czasu pracy i limit nadgodzin (F37)

Raport pokazuje pracowników, którzy w okresie (domyślnie poprzedni miesiąc, jak w raportach 10 i 11) mieli więcej godzin, niż wynika z ich etatu. Okresem rozliczeniowym jest miesiąc kalendarzowy. Zapytanie to łańcuch CTE, z których każde liczy jedną rzecz:

| CTE | Co liczy |
|---|---|
| `params` | okres, początek roku, dzień pracy 8 h, płatna przerwa 15 min |
| `shift_hours` | każda zmiana z opublikowanego grafiku od 1 stycznia, razem z rejestracjami pracownika (wejście, wyjście, przerwa) |
| `worked` | na pracownika i miesiąc: czas zaplanowany, czas zarejestrowany (tylko zmiany z wejściem i wyjściem, przerwa ponad 15 min odliczona jak w raporcie 11) oraz liczba zmian do wyjaśnienia (F32: spóźnienie albo tylko jedno z dwóch zdarzeń) |
| `contract_period` | koniec każdej umowy z uwzględnieniem ostatniego aneksu (F15) |
| `daily_terms` | każdy dzień roboczy miesięcy z pracą (poniedziałek–piątek, bez dni wolnych oddziału) z etatem i limitem z umowy albo z ostatniego aneksu obowiązującego w tym dniu |
| `norm` | norma miesiąca = suma `8 h × etat` po dniach roboczych |
| `monthly` | przekroczenie = `GREATEST(czas − norma, 0)`, osobno dla planu i dla rejestracji |
| `period_limit` | limit obowiązujący w ostatnim dniu roboczym okresu |
| `totals` | wartości z okresu i suma przekroczeń rzeczywistych (z rejestracji) od 1 stycznia |

Status: `no_overtime_allowed`, gdy limit jest NULL (umowa nie przewiduje nadgodzin, np. zlecenie), `limit_exceeded`, gdy suma od początku roku przekracza limit, a w pozostałych przypadkach `within_limit`. Raport pokazuje tylko wiersze z przekroczeniem w okresie.

**Uproszczenie.** Raport liczy normę dla pracownika, a nie dla każdej umowy osobno. Gdyby jednego dnia obowiązywały dwie umowy, ich etaty by się zsumowały. W danych nie ma umów nakładających się w czasie (sprawdzone zapytaniem z `generator/check_data.sql`: 0 par).

**Wydajność.** Koniec umowy liczy funkcja `contract_effective_end`. Bez `MATERIALIZED` planer wstawił CTE `contract_period` w miejsce użycia i wywoływał funkcję dla każdej pary (dzień, umowa), czyli ok. miliona razy. Raport trwał wtedy 14 s. Z `MATERIALIZED` funkcja liczy się raz na umowę, a raport trwa ok. 2,6 s, z czego ok. 0,8 s to kompilacja JIT.

**Wynik na naszych danych.** Grafiki obejmują wrzesień–grudzień 2026, a rejestracje kończą się 8 listopada 2026 (dzień uruchomienia generatora). Za listopad 2026 raport zwraca 2825 pracowników: 2577 `within_limit` i 248 `no_overtime_allowed`. Nikt nie ma `limit_exceeded`, bo dane obejmują tylko trzy miesiące, a największa suma przekroczeń to ok. 16 h przy limicie 150 h. Przekroczenia rzeczywiste za listopad wynoszą 0, bo rejestracji jest tylko 8 dni. Przekroczenia planowane są widoczne.

---

## 3. Weryfikacja poprawności i spójności danych

### 3.1. Skrypt `sql/08_data_verification.sql`

Skrypt tylko czyta dane. Każde sprawdzenie liczy wiersze, które łamią regułę, więc wynik 0 oznacza OK. Triggery z zajęć 8 pilnują tylko nowych zmian, a skrypt sprawdza dane, które już są w bazie.

| Sprawdzenie | Reguła | Wynik |
|---|---|---|
| declaration outside its contract | F24: deklaracja mieści się w okresie umowy (koniec z aneksu) | 0, OK |
| contradictory declarations of one employee | F24: brak „dostępny” i „niedostępny” w tym samym czasie w dwóch umowach | 0, OK |
| employment contract without overtime limit | F15: umowa o pracę ma limit | 0, OK |
| assignment on a day without a contract | F25: brak przydziałów poza umową, w tym poza umową skróconą aneksem | 0, OK |
| assignment during declared unavailability | F24/F25: brak przydziałów w czasie zadeklarowanej niedostępności | 0, OK |
| declaration deleted by the migration still present | migracja: każda usunięta deklaracja zniknęła z `Availability` | 0, OK |
| department month with more than one active schedule | założenie raportów 8 i 19: jedna nie-archiwalna wersja grafiku działu w miesiącu | 0, OK |

Uzgodnienie migracji: 8478 deklaracji w bazie + 230 zapisanych w Audit = 8708, czyli tyle, ile było przed migracją.

Skrypt sprawdziliśmy też w drugą stronę. W transakcji zakończonej `ROLLBACK` wprowadziliśmy trzy błędy: umowę o pracę bez limitu, deklarację poza umową i niedostępność w czasie istniejącego przydziału. Trzy odpowiednie sprawdzenia pokazały FAIL z wartością 1. Testy więzów z zajęć 8 (`sql/07_modification_tests.sql`) nadal dają 18 × OK, a cały plik raportów wykonuje się bez błędów.

### 3.2. Ręczne sprawdzenie raportu 19

Janina Ulfik (id 835, dział Magazyn, Oddział Czeladź): umowa o pracę na czas nieokreślony, pełny etat, limit 150 h, bez aneksów. Dni wolne oddziału w listopadzie to 1.11 (niedziela, więc nie zmienia normy), 6.11 (piątek, dzień integracji) i 11.11 (środa).

| Miesiąc | Dni robocze | Norma | Zaplanowano | Zarejestrowano | Przekroczenie rzeczywiste |
|---|---:|---:|---:|---:|---:|
| wrzesień | 22 | 176 h | 23 zmiany = 184 h | 187,67 h | 11,67 h |
| październik | 22 | 176 h | 22 zmiany = 176 h | 180,11 h | 4,11 h |
| listopad | 21 − 2 = 19 | 152 h | 21 zmian = 168 h | 40,12 h (do 8.11) | 0 h |

Suma przekroczeń od początku roku: 11,67 + 4,11 = 15,8 h, czyli 10,5% limitu 150 h. Raport 19 pokazuje dla niej: norma 152, zaplanowano 168, przekroczenie planowane 16, suma od początku roku 15,8, limit 150, wykorzystanie 10,5%, `within_limit`. Wyniki są zgodne.

Przekroczenia rzeczywiste we wrześniu i październiku nie są pełnymi zmianami, tylko minutami: generator zapisuje wejście do 10 min przed zmianą, a wyjście do 15 min po niej. W listopadzie norma jest mniejsza o dwa dni wolne, a grafik ma 21 zmian, stąd 16 h przekroczenia planowanego.

---

## 4. Koszt złączenia z Contract (EXPLAIN zapytania 8)

Na zajęciach 8 zapowiedzieliśmy pomiar kosztu dodatkowego złączenia. Porównujemy `sql/explain/after.txt` (zajęcia 6: indeksy, schemat przed migracją) z `sql/explain/after_migration.txt` (`sql/05_explain.sql` uruchomiony 2026-12-14 na bazie po migracji).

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
2. Przycisk **Zaj9: weryfikacja danych** w VS Code (albo `docker compose exec -T postgres psql -X -U projektowaniebazdanych -d ewidencja_czasu_pracy < sql/08_data_verification.sql`): 7 × OK i uzgodnienie 8478 + 230 = 8708. Omówić 2–3 sprawdzenia z tabeli 3.1.
3. DBeaver, `sql/03_reports copy.sql`: tabela z sekcji 2, czyli które raporty zmieniono i dlaczego. Uruchomić raport 3 (`Ctrl+Enter`) i pokazać kolumnę limitu.
4. Raport 19: przejść przez tabelę CTE z sekcji 2.1, uruchomić i odszukać Janinę Ulfik. Porównać z ręcznym przeliczeniem z sekcji 3.2.
5. Jeśli padnie pytanie o wydajność: `MATERIALIZED` w raporcie 19 (14 s → 2,6 s) i koszt złączenia w raporcie 8 (sekcja 4).

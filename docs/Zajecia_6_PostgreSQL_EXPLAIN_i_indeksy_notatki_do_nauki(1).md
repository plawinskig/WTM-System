# Zajęcia 6 — faza fizyczna bazy danych
## EXPLAIN, indeksy i optymalizacja zapytań w PostgreSQL

**Notatki do zrozumienia tematu i przygotowania się do odpowiedzi ustnej.**  
Projekt: **system zarządzania czasem pracy pracowników**, baza **PostgreSQL uruchomiona lokalnie przez Supabase**, schemat **`work_time`**, analiza w **DBeaver**.  

> **Jak korzystać z notatek?** Najpierw przeczytaj sekcje 1–5 (podstawy, **w tym 5.4 o Twoich indeksach**). Następnie sekcję 6 (wyniki z TWOJEJ bazy). Na koniec spróbuj odpowiedzieć bez podglądania na pytania z sekcji 10. Nie chodzi o wyuczenie liczb na pamięć, tylko o umiejętność powiedzenia *co zrobił PostgreSQL, dlaczego i czy była poprawa*.

---

## 0. Najważniejsza myśl z całych zajęć

**Optymalizacja zapytań to wybór takiego sposobu uzyskania wyniku, aby baza zużyła możliwie mało czasu i zasobów.**

Na szybkość wpływają m.in.:

1. **Zapis zapytania SQL** — np. czy filtr pozwala użyć indeksu.
2. **Indeksy** — dodatkowe struktury pomagające wyszukiwać rekordy bez konieczności przeglądania całej tabeli.
3. **Plan wykonania** — kolejność i sposób odczytów, połączeń tabel, filtrowania i sortowania, wybrany przez PostgreSQL.
4. **Dane i statystyki** — ile rekordów jest w tabelach, ile pasuje do warunków, jak rozłożone są wartości.
5. **Warunki pomiaru** — pamięć podręczna, obciążenie komputera i rzeczywista liczba przetwarzanych danych.

**Najważniejszy wniosek z naszych eksperymentów:** indeksy nie zawsze przyspieszają. Zapytanie 8 bardzo przyspieszyło, ale zapytanie 15 zwolniło. Czasem lepiej przepisać zapytanie (warianty A1/A2 i B), niż bez zastanowienia dodawać kolejne indeksy.

### Co prowadzący chce sprawdzić?

W treści zadania są **trzy wymagania**:

- **Punkt 1:** rozumiesz `EXPLAIN`, potrafisz przeczytać plan PostgreSQL i wyjaśnić, na czym polega optymalizacja.
- **Punkt 2:** potrafisz dobrać indeks, wytłumaczyć jego działanie, zalety i wady; znasz typy indeksów PostgreSQL.
- **Punkt 3:** potrafisz porównać własne zapytania **przed i po indeksowaniu**, wskazać zmiany planu i czasu, a także zaproponować inną wersję SQL.

Właśnie w tej kolejności najlepiej o tym opowiadać.

---

# 1. Co właściwie robi PostgreSQL po otrzymaniu SELECT-a?

Wyobraź sobie zapytanie: „pokaż zmiany zaplanowane na jutro”. Można je wykonać na różne sposoby:

- Odczytać wszystkie wiersze tabeli `Shift` i sprawdzić datę każdego z nich.
- Zajrzeć do indeksu po `start_time` i znaleźć tylko wiersze z jutrzejszego zakresu.
- Jeśli zapytanie łączy kilka tabel, najpierw wybrać małą część jednej tabeli, a dopiero potem szukać pasujących rekordów drugiej.

**Optymalizator (planner)** wybiera przewidywaną najtańszą strategię. PostgreSQL na podstawie zapytania, indeksów, parametrów i statystyk danych tworzy **plan wykonania**. Następnie **wykonawca (executor)** realizuje ten plan.

Ważne rozróżnienie:

- **Koszt planu (`cost`)** jest *oszacowaniem* optymalizatora w umownych jednostkach. **Nie oznacza milisekund**.
- **Czas (`actual time` i `Execution Time`)** pochodzi z rzeczywistego wykonania, gdy użyjemy `ANALYZE`.
- **Plan „tańszy” według oszacowania** nie musi być najszybszy w każdym pojedynczym pomiarze, bo dochodzą warunki sprzętowe i błędy estymacji.

### Skąd planer wie, ile jest danych?

PostgreSQL wykorzystuje statystyki dotyczące tabel i kolumn: m.in. szacowane liczby wierszy, rozkład wartości i częstość powtarzania danych. Aktualizuje je m.in. polecenie:

```sql
ANALYZE;
```

`ANALYZE` **nie jest tym samym co `EXPLAIN ANALYZE`**:

- `ANALYZE` — zbiera statystyki o tabelach dla planera;
- `EXPLAIN ANALYZE SELECT ...` — uruchamia konkretne zapytanie i mierzy jego wykonanie.

Jeśli po załadowaniu wielu danych statystyki są nieaktualne, PostgreSQL może błędnie oszacować, ile rekordów przejdzie przez filtr, a przez to wybrać gorszy sposób łączenia tabel lub skanowania.

**Odpowiedź ustna:** „Optymalizator PostgreSQL bierze pod uwagę możliwe plany wykonania i szacuje ich koszt na podstawie statystyk. Wybiera najtańszy według swojego modelu, a EXPLAIN pozwala ten wybór obejrzeć”.

---

# 2. EXPLAIN — co robi i jak go używać?

## 2.1. Cztery polecenia, które warto znać

```sql
-- 1. Tylko plan przewidywany — bez uruchamiania SELECT-a
EXPLAIN
SELECT * FROM work_time."Shift";

-- 2. Plan + rzeczywisty pomiar wykonania
EXPLAIN ANALYZE
SELECT * FROM work_time."Shift";

-- 3. Plan + wykonanie + informacja o dostępie do buforów
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM work_time."Shift";

-- 4. To samo, ale wynik w JSON do narzędzia wizualizującego
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT * FROM work_time."Shift";
```

W twoim skrypcie `05_explain.sql` użyto przede wszystkim **`EXPLAIN (ANALYZE, BUFFERS)`**. To dobry wybór do zajęć, bo widać **zarówno decyzje planera, jak i rzeczywiste wykonanie**.

**Uwaga:** `EXPLAIN ANALYZE` naprawdę wykonuje instrukcję. Dla `SELECT` jest to zwykle bezpieczny pomiar, ale dla `UPDATE`, `DELETE` i `INSERT` oznacza wykonanie zmian! Do testowania takich instrukcji można użyć transakcji zakończonej `ROLLBACK`, np. `BEGIN; EXPLAIN ANALYZE UPDATE ...; ROLLBACK;`.

## 2.2. Jak wygląda zwykły plan?

Na przykład (schemat poglądowy, nie dosłowny wynik z bazy):

```text
Aggregate  (cost=0.30..6.00 rows=1 width=8)
           (actual time=0.05..0.06 rows=1 loops=1)
  -> Index Only Scan using ix_shift_start_time on "Shift"
       (cost=0.30..5.70 rows=71 width=0)
       (actual time=0.01..0.05 rows=72 loops=1)
       Index Cond: (start_time >= ... AND start_time < ...)
       Heap Fetches: 0
Planning Time: 0.6 ms
Execution Time: 0.16 ms
```

**Czytaj od dołu drzewa do góry.** Najpierw `Index Only Scan` wybiera wiersze, następnie `Aggregate` je zlicza. W planach PostgreSQL wyniki niższych węzłów są przekazywane do rodziców.

## 2.3. Pola planu, o które prowadzący może zapytać

| Pole / napis | Co oznacza po ludzku? | Na co patrzeć? |
|---|---|---|
| `cost=0.30..5.70` | Szacowany koszt startu i całego węzła | Porównuj koszt *szacowany*, nie myl z czasem w ms |
| `rows=71` | Ile wierszy optymalizator **przewidywał** | Porównaj z `actual rows` |
| `width=0` | Przewidywana średnia szerokość zwracanego wiersza (bajty) | Może wpływać na koszt przetwarzania |
| `actual time=0.01..0.05` | Rzeczywisty czas do pierwszego i ostatniego wiersza węzła | W milisekundach, tylko przy `ANALYZE` |
| `actual rows=72` | Ile wierszy rzeczywiście zwrócił węzeł | Czy liczba pasuje do `rows`? |
| `loops=1` | Ile razy dany węzeł został uruchomiony | Duże `loops` potrafi zdradzić kosztowne powtórzenia |
| `Filter` | Warunek sprawdzany na rekordach odczytywanych z tabeli | Czy dużo odrzucono? |
| `Index Cond` | Warunek zastosowany w samym indeksie | Wskazuje rzeczywiste użycie indeksu do ograniczania odczytu |
| `Rows Removed by Filter` | Ile wierszy odpadło przez filtr | Duża liczba może sugerować nieefektywny dostęp |
| `Heap Fetches` | Ile razy `Index Only Scan` musiał zajrzeć do danych tabeli | `0` to w tym planie bardzo dobry wynik |
| `Planning Time` | Czas przygotowania planu | Zwykle mniejszy niż czas wykonania, ale nie zawsze |
| `Execution Time` | Czas rzeczywistego wykonania zapytania | Najprostsza metryka do porównania |

**Dwa szczegóły, które robią dobre wrażenie podczas odpowiedzi:**

1. Przy `loops > 1` liczby `actual rows` i czasy w węźle są zazwyczaj podawane **w przeliczeniu na jedno wykonanie**. Nie można bezmyślnie odczytywać ich jako sumy dla całego zapytania.
2. Koszty i liczby bloków w planach mogą obejmować także **potomne węzły**. Nie sumuj ich po całym drzewie, bo łatwo policzyć tę samą pracę kilka razy.

## 2.4. Co oznacza BUFFERS?

Wynik `BUFFERS` może zawierać m.in.:

- `shared hit` — odwołania do bloków znalezionych we współdzielonym cache PostgreSQL (`shared_buffers`);
- `shared read` — odczyty bloków do buforów PostgreSQL; **nie każdy taki odczyt oznacza fizyczne czytanie z SSD**, bo po drodze może działać cache systemu operacyjnego;
- `shared dirtied` — bloki oznaczone jako zmodyfikowane;
- `shared written` — bloki zapisane;
- `temp read` / `temp written` — dostęp do bloków tymczasowych, np. przy sortowaniu/agregacji przekraczającej możliwości pamięci.

**Ważne:** `shared hit` to nie „liczba różnych stron w pamięci” — licznik może uwzględniać wielokrotne trafienia do tych samych bloków. Większy `hit` nie zawsze jest zły, a mniejszy `read` nie wystarcza sam w sobie, aby udowodnić przyspieszenie.

---

# 3. Jak czytać operacje w drzewie EXPLAIN?

## 3.1. Odczyty tabel i indeksów

### `Seq Scan` — skanowanie sekwencyjne

PostgreSQL przegląda tabelę po kolei i sprawdza interesujące warunki. To odpowiednik „przejdź po wierszach i sprawdź każdy”.

**Nie musi być złe!** Dla małej tabeli albo gdy zapytanie potrzebuje znacznej części rekordów, przejście po całej tabeli może być tańsze niż wielokrotne skakanie po indeksie.

### `Index Scan` — skanowanie przez indeks

Silnik korzysta z indeksu do odnalezienia pasujących lokalizacji i zwykle pobiera odpowiednie wiersze tabeli. Jest korzystny szczególnie przy selektywnych warunkach (gdy pasuje niewielka część danych).

### `Index Only Scan` — odczyt bez pobierania pełnych rekordów

PostgreSQL potrafi odpowiedzieć na zapytanie na podstawie indeksu (i informacji o widoczności wierszy). Przy sprzyjających warunkach nie musi zaglądać do tabeli. Wskaźnik `Heap Fetches: 0` oznacza, że podczas tego pomiaru nie trzeba było pobierać rekordów z tzw. heap.

### `Bitmap Index Scan` + `Bitmap Heap Scan`

Dwuetapowe działanie:

1. Indeks wyznacza lokalizacje pasujących rekordów.
2. Baza odwiedza potrzebne strony tabeli i pobiera dane.

Takie połączenie jest często sensowne, gdy pasuje więcej rekordów niż przy bardzo wąskim `Index Scan`, ale nie cała tabela.

## 3.2. Łączenie tabel (`JOIN`)

| Operacja | Intuicja | Kiedy może mieć sens? |
|---|---|---|
| `Nested Loop` | Dla kolejnych wierszy z jednej strony szukamy dopasowań po drugiej | Dobrze przy małym zbiorze zewnętrznym i tanim dostępie po indeksie; gorzej przy bardzo wielu kosztownych powtórzeniach |
| `Hash Join` | Tworzymy strukturę haszującą po jednej stronie, potem wyszukujemy dopasowania z drugiej | Często dobre dla większych zbiorów i warunków równości |
| `Merge Join` | Łączymy dwa strumienie uporządkowane według klucza | Dobre, gdy dane są już posortowane lub można je tanio uporządkować |

**Bardzo ważne:** nazwa metody nie mówi automatycznie, czy plan jest dobry. `Nested Loop` może być świetny albo fatalny — liczą się liczby wierszy, liczba powtórzeń, sposób dostępu i czas.

## 3.3. Pozostałe operacje, które masz w swoich planach

- **`Sort`** — sortowanie (`ORDER BY`, przygotowanie do grupowania lub złączenia). Patrz, czy użyto pamięci (`quicksort`, `Memory`) czy plików tymczasowych.
- **`Aggregate` / `HashAggregate` / `GroupAggregate`** — obliczanie `COUNT`, `SUM`, `AVG`, `GROUP BY` itd.
- **`WindowAgg`** — liczenie funkcji okienkowych, np. procentu względem całości przy użyciu `OVER ()`.
- **`Gather` / `Gather Merge`** — zbieranie wyników od równoległych pracowników; `Gather Merge` zachowuje uporządkowanie strumieni.
- **`Memoize`** — cache wyników powtarzających się wyszukań w `Nested Loop`, np. wielokrotnych odwołań do tego samego `shift_id`.
- **`CTE Scan`** — odczyt wyniku pomocniczego zapytania `WITH`; nie każdy CTE wymaga fizycznego materializowania.
- **`Materialize`** — zachowanie części pośrednich danych do ponownego użycia.

### Jak samodzielnie odczytać nieznany plan — 6 kroków

1. **Sprawdź `Execution Time`** — ile trwało całe zapytanie?
2. **Znajdź duże tabele** — np. `Registration`, która w naszym eksperymencie ma ponad 600 tys. rekordów.
3. **Popatrz, skąd dane są pobierane** — `Seq Scan`, `Index Scan`, `Bitmap...`?
4. **Sprawdź `rows` / `actual rows` i `loops`** — czy planner dobrze przewidział wielkość zbioru i czy coś powtarza się setki razy?
5. **Prześledź JOIN, SORT, AGGREGATE** — gdzie może być dużo pracy?
6. **Porównaj z drugim planem** — co faktycznie się zmieniło i czy zmiana przełożyła się na czas/zasoby?

---

# 4. Indeksy — czym są, a czym NIE są?

## 4.1. Intuicja

Indeks bazy danych jest podobny do **indeksu haseł na końcu podręcznika**. Zamiast przeglądać książkę od pierwszej strony, szybko odnajdujesz pozycję hasła. W PostgreSQL indeks jest osobną strukturą ułatwiającą dotarcie do rekordów spełniających warunek.

**Ale indeks ma koszt:** zajmuje miejsce i trzeba go aktualizować przy zmianie danych. Dlatego nie robi się indeksu na każdej kolumnie.

## 4.2. Klucz główny, obcy i indeks — nie myl ich

- **`PRIMARY KEY` (klucz główny):** jednoznacznie identyfikuje rekord; wartości nie mogą być `NULL`. PostgreSQL tworzy do niego **unikalny indeks**.
- **`UNIQUE`:** pilnuje unikalności wskazanych wartości; PostgreSQL również tworzy indeks wspierający takie ograniczenie.
- **`FOREIGN KEY` (klucz obcy):** pilnuje spójności odniesień, np. `Registration.employee_id` wskazuje istniejącego pracownika. **Samo zadeklarowanie FK nie tworzy automatycznie indeksu po stronie kolumny odwołującej się.**
- **`INDEX`:** przyspiesza określone sposoby dostępu do danych. Zwykły indeks nie jest dodatkową relacją i **nie gwarantuje unikalności** (chyba że użyto `UNIQUE INDEX`).

**Przykłady z naszego projektu:**

- `"Employee".employee_id` — klucz główny;
- `"Registration".employee_id` — klucz obcy do pracownika;
- `ix_registration_employee` — indeks, którego użycie widzimy w planie zapytania 10 i 15;
- `uq_assignment_shift_employee` — indeks od ograniczenia `UNIQUE (shift_id, employee_id)` w tabeli `Assignment`.

**Możliwa odpowiedź na pytanie „jakie klucze utworzyliście?”:** „Klucze główne i obce zdefiniowaliśmy przy tworzeniu modelu relacyjnego. Na tych zajęciach skupiliśmy się na indeksach optymalizujących konkretne zapytania; nie należy utożsamiać indeksu z kluczem obcym”.

## 4.3. Jak utworzyć indeks?

Przykładowa **składnia poglądowa** (nie uruchamiaj jej bez sprawdzenia obecnych indeksów — w Twojej bazie może już istnieć równoważny indeks):

```sql
CREATE INDEX idx_shift_example
ON work_time."Shift" (start_time);
```

To domyślnie **B-tree**. Aby usunąć samodzielnie utworzony indeks, można użyć `DROP INDEX`, ale **nie usuwaj indeksów utrzymujących `PRIMARY KEY` lub `UNIQUE`** bez zrozumienia zależności.

### Jak sprawdzić, jakie indeksy masz naprawdę?

```sql
SELECT tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'work_time'
ORDER BY tablename, indexname;
```

Wynik pokazuje definicję indeksu: kolumny, typ, ewentualne `WHERE` (dla indeksu częściowego). **To ważniejsze niż zgadywanie po samej nazwie indeksu.**

> **Teraz mamy też `04_indexes.sql`.** Znamy więc dokładnie **9 nowych indeksów** dodanych do schematu `work_time` i możemy porównać zamierzenie z tym, co PostgreSQL rzeczywiście wybrał w zapisanych planach. Zobacz sekcję 5.4.

---

# 5. Typy indeksów PostgreSQL — o co może zapytać prowadzący?

**Wymaganie z polecenia:** znać zalety, wady i sytuacje, w których najlepiej stosować poszczególne typy.

| Typ indeksu | Co robi / kiedy pomaga | Zalety | Wady / ograniczenia | Czy przyda się w naszym projekcie? |
|---|---|---|---|---|
| **B-tree** | Równość (`=`), zakresy (`<`, `>=`, `BETWEEN`), często `ORDER BY` | Uniwersalny, bardzo dobry dla ID i dat | Zajmuje miejsce, trzeba aktualizować go przy zapisach | **Tak — najważniejszy** |
| **Hash** | Porównania równości `=` | Dedykowany do równości | Nie obsługuje zakresów i sortowania tak jak B-tree; B-tree często jest równie praktyczny | Zwykle nie ma potrzeby |
| **GIN** | Wielowartościowe dane, np. tablice, `jsonb`, wyszukiwanie tekstu | Bardzo dobry, gdy jeden rekord ma wiele wyszukiwalnych elementów | Koszt utrzymania, zapisu i miejsca może być znaczący | Raczej nie w obecnych raportach |
| **GiST** | Wyszukiwanie przestrzenne, zakresy, podobieństwo (zależnie od operatorów) | Elastyczny dla danych innych niż proste liczby i tekst | Specjalistyczny; trzeba dobrać odpowiednią klasę operatorów | Nie jest tu kluczowy |
| **SP-GiST** | Dane dające się dzielić przestrzennie, np. punkty | Może być bardzo skuteczny dla specyficznych struktur | Mniej uniwersalny, zależy od typu danych i operatorów | Raczej nie |
| **BRIN** | Ogromne tabele, gdzie wartości korelują z kolejnością fizycznego zapisu, np. log zdarzeń po dacie | Mały rozmiar, tani dla bardzo dużych zbiorów | Przy słabej korelacji może przepuścić wiele zbędnych stron do ponownego sprawdzenia | Ewentualnie duża `Registration`, jeśli dane są faktycznie uporządkowane w czasie |

**Najłatwiejsza odpowiedź do zapamiętania:** „W naszym systemie dominują identyfikatory i daty, dlatego najrozsądniejszym domyślnym wyborem jest B-tree. Inne metody PostgreSQL istnieją, ale wybór indeksu musi odpowiadać operatorom i charakterowi danych”.

## 5.1. Inne ważne *rodzaje definicji* indeksów

Prowadzący może pytać o coś więcej niż nazwę metody B-tree/GIN/etc.

### Indeks wielokolumnowy

```sql
-- POGŁĄDOWO, nie twórz bez sprawdzenia obecnych indeksów
CREATE INDEX idx_example_employee_time
ON work_time."Registration" (employee_id, event_time);
```

Przydatny np. do `WHERE employee_id = ? AND event_time >= ?`. **Kolejność kolumn ma znaczenie.** W B-tree warunki równości na pierwszych kolumnach oraz zakres na kolejnej kolumnie zwykle najlepiej ograniczają obszar skanowania indeksu. Nie zakładaj, że indeks `(employee_id, event_time)` jest identyczny jak `(event_time, employee_id)`.

### Indeks częściowy (`PARTIAL INDEX`)

Indeksuje tylko podzbiór wierszy, np. te, które mają określony status:

```sql
-- PRZYKŁAD DYDAKTYCZNY, nie kopia istniejącego indeksu
CREATE INDEX idx_pending_example
ON work_time."Registration" (employee_id, event_time)
WHERE verification_status IN ('unverified', 'needs_explanation');
```

**Zaleta:** mniejszy indeks, skupiony na rekordach interesujących konkretne zapytanie. **Wada:** nie pomoże zapytaniu, którego warunek nie pasuje do predykatu indeksu. W Twoim projekcie jest taki rzeczywisty indeks: `ix_registration_pending`, opisany dokładnie w sekcji 5.4.

### Indeks na wyrażeniu (`EXPRESSION INDEX`)

Może indeksować np. wynik wyrażenia zależnego od kolumny. Dzięki temu również filtr ze zdefiniowanym w indeksie wyrażeniem może wykorzystać indeks.

**Ale:** w naszych wariantach A1/A2 bardziej naturalne jest przepisanie warunku na zakres po `start_time`, aby wykorzystać zwykły indeks, zamiast koniecznie tworzyć indeks na rzutowaniu daty.

### Indeks pokrywający (`INCLUDE`)

Indeks może przechowywać dodatkowe kolumny potrzebne do odczytu, dzięki czemu pewne zapytania kwalifikują się do `Index Only Scan`. Trzeba jednak uwzględnić rozmiar indeksu oraz to, że widoczność rekordów może nadal wymagać odczytu tabeli (`Heap Fetches`).

## 5.2. Wady indeksowania — to koniecznie powiedz

1. **Zajmuje dodatkowe miejsce na dysku.**
2. **Spowalnia modyfikacje danych**, bo `INSERT`, `UPDATE` i `DELETE` mogą wymagać utrzymania indeksów.
3. **Nie zawsze pomaga** — przy odczycie większości tabeli `Seq Scan` może być szybszy.
4. **Może zmienić plan na gorszy** — mamy taki przypadek w zapytaniu 15.
5. **Może dublować już istniejący indeks** — szczególnie gdy `PRIMARY KEY` albo `UNIQUE` już stworzyły odpowiednią strukturę.
6. **Wymaga oceny rzeczywistych zapytań**, a nie kierowania się samą nazwą kolumny.

## 5.3. Kiedy warto rozważyć indeks?

**Sygnały:** często używany warunek `WHERE`, wyszukiwanie po `employee_id`, filtrowanie po dacie, kolumny `JOIN`, sortowanie, duża tabela i wysoka selektywność filtra, wielokrotnie wykonywane podzapytanie.

**Przepis myślenia:** „Które rekordy chcę znaleźć? Po jakiej kolumnie? Ile ich jest? Czy indeks już istnieje? Czy plan rzeczywiście z niego skorzystał? Czy czas wykonania się poprawił?”.

---

## 5.4. KONKRETNE INDEKSY Z `04_indexes.sql` — to warto umieć obronić

**To są rzeczywiste definicje z Twojego projektu, nie przykłady wymyślone do nauki.** Skrypt dodaje **9 indeksów**; wszystkie używają domyślnej metody **B-tree**, ponieważ nie podano `USING` (zatem nie są to indeksy typu Hash czy GIN).

### Krótka mapa: co dodaliśmy i po co?

| Indeks | Tabela i kolumny | Powód utworzenia | Gdzie rzeczywiście widać go w zapisanych planach „po”? |
|---|---|---|---|
| `ix_assignment_employee` | `Assignment(employee_id)` | Szybko znaleźć przydziały **konkretnego pracownika** | **10** (`Index Scan`) |
| `ix_absence_employee` | `Absence(employee_id)` | Sprawdzić nieobecności pracownika bez skanowania całej tabeli | **8** (`Index Scan`) |
| `ix_availability_employee` | `Availability(employee_id)` | Sprawdzić zadeklarowaną dostępność pracownika | **8** (`Bitmap Index Scan`) |
| `ix_employee_team` | `Employee(team_id)` | Znaleźć pracowników wskazanego zespołu | **8, 9** |
| `ix_shift_schedule` | `Shift(schedule_id)` | Znaleźć zmiany danego grafiku | **8, 9** |
| `ix_registration_employee` | `Registration(employee_id)` | Szybko znaleźć zdarzenia konkretnego pracownika | **10** (pomaga), **15** (wybrany plan jest wolniejszy) |
| `ix_contract_employee_start` | `Contract(employee_id, start_date)` | Dla pracownika wyszukać umowy z początkiem w określonym zakresie | **8** (`Index Scan`) |
| `ix_shift_start_time` | `Shift(start_time)` | Warunki zakresowe daty/godziny rozpoczęcia zmiany | **7, 8, 14, A2, B** (własne plany po indeksowaniu) |
| `ix_registration_pending` | `Registration(employee_id)` + `INCLUDE (...)`, `WHERE (...)` | Mniejszy indeks dla zdarzeń wymagających weryfikacji; możliwość `Index Only Scan` | **16** (`Index Only Scan`) |

**Istotna różnica:** komentarze w `04_indexes.sql` wskazują, do jakich zapytań *chcieliśmy* używać indeksów, ale **optymalizator sam wybiera plan**. Dlatego np. `ix_assignment_employee` jest w komentarzu przypisany do 8, 9 i 10, natomiast w otrzymanych planach „po” rzeczywiście pojawia się w **zapytaniu 10**. To nie oznacza, że indeks jest uszkodzony: dla innych zapytań planer wybrał inne ścieżki, w tym indeksy już istniejące z `UNIQUE`.

### Dlaczego aż pięć indeksów na pojedynczych kluczach obcych?

W systemie często pytamy: „pokaż **wszystkie nieobecności tego pracownika**” albo „pokaż **wszystkie zmiany tego grafiku**”. Indeks po `employee_id` lub `schedule_id` umożliwia szybkie odszukanie powiązanych rekordów, szczególnie gdy takie wyszukiwanie odbywa się wiele razy w `JOIN` lub `EXISTS`.

```sql
-- Rzeczywiste indeksy z projektu:
CREATE INDEX IF NOT EXISTS "ix_absence_employee"
    ON work_time."Absence" ("employee_id");

CREATE INDEX IF NOT EXISTS "ix_shift_schedule"
    ON work_time."Shift" ("schedule_id");
```

**Pytanie prowadzącego:** „Czy nie wystarczy, że `employee_id` jest kluczem obcym?”

**Odpowiedź:** „Nie. PostgreSQL kontroluje istnienie wskazanego pracownika dzięki `FOREIGN KEY`, ale nie zakłada automatycznie indeksu na kolumnie odwołującej. Tworzymy go, jeśli nasze zapytania często wyszukują rekordy po tym polu”.

### Dlaczego `ix_assignment_employee`, skoro mamy już `uq_assignment_shift_employee`?

W `01_schema.sql` jest ograniczenie:

```sql
CONSTRAINT "uq_assignment_shift_employee" UNIQUE ("shift_id", "employee_id")
```

Daje ono automatyczny indeks B-tree zaczynający się od `shift_id`. Jest znakomity przy wyszukiwaniu pary `(shift_id, employee_id)` i zwykle przy wyszukiwaniu po samym **`shift_id`**. Ale zapytanie „wszystkie przydziały *pracownika* o `employee_id = X`” dotyczy **drugiej kolumny**. Dedykowany indeks po `employee_id` może być do tego skuteczniejszy. PostgreSQL potrafi czasem wykorzystać indeks wielokolumnowy także dla innych warunków, lecz pierwsza kolumna ma zwykle kluczowe znaczenie dla ograniczenia przeszukiwanego zakresu.

**Zapamiętaj:** indeks `(A, B)` nie jest automatycznie równoważny indeksowi `(B, A)`.

### Dlaczego `ix_contract_employee_start` ma DWIE kolumny?

```sql
CREATE INDEX IF NOT EXISTS "ix_contract_employee_start"
ON work_time."Contract" ("employee_id", "start_date");
```

Najpierw wybieramy **jednego pracownika** (`employee_id = ...`), a potem jego umowy rozpoczynające się przed lub po określonej dacie (`start_date <= ...`). To typowy wzorzec dla B-tree: **równość na pierwszej kolumnie, warunek zakresowy na następnej**.

**Dlaczego nie odwrotnie?** Przy tych zapytaniach ważne jest, żeby na początku zawęzić indeks do jednego pracownika. Indeks `(start_date, employee_id)` miałby inny porządek i mógłby być mniej korzystny dla takiego wzorca filtrowania. W zapytaniu 8 widać wykorzystanie `ix_contract_employee_start`.

### Dlaczego `ix_shift_start_time`?

```sql
CREATE INDEX IF NOT EXISTS "ix_shift_start_time"
ON work_time."Shift" ("start_time");
```

Ten indeks pomaga szukać zmian w **zakresie dat**, np. od początku jutrzejszego dnia do początku pojutrza. Właśnie na nim działa `Index Only Scan` w wariancie A2, podczas gdy A1 (`CAST(start_time AS DATE)`) wykonuje `Seq Scan`.

**Uwaga:** indeks po `start_time` nie musi pomagać w każdym zapytaniu korzystającym z tej kolumny, np. gdy ma zostać odczytana duża część tabeli.

### Indeks częściowy + pokrywający: `ix_registration_pending`

To najbardziej zaawansowany indeks z tego pliku:

```sql
CREATE INDEX IF NOT EXISTS "ix_registration_pending"
ON work_time."Registration" ("employee_id")
INCLUDE ("verification_status", "event_time")
WHERE "verification_status" IN ('unverified', 'needs_explanation');
```

Warto wyjaśnić **trzy osobne elementy**:

1. **`(employee_id)`** — klucz indeksu, według którego dane są uporządkowane i mogą być wyszukiwane.
2. **`WHERE ...`** — indeks **częściowy**: przechowuje tylko wpisy o statusach `unverified` albo `needs_explanation`, a nie wszystkie rejestracje.
3. **`INCLUDE (verification_status, event_time)`** — indeks przechowuje także dodatkowe kolumny potrzebne w raporcie, ale nie są one kolumnami klucza służącymi do porządkowania B-tree. To może umożliwić **`Index Only Scan`**.

**Dowód z Twojego wyniku:** zapytanie **16** po indeksowaniu użyło `Index Only Scan` na `ix_registration_pending` z `Heap Fetches: 0`. Jednak całe zapytanie nadal musiało wykonać złączenia, agregację i sortowanie, więc zysk wyniósł tylko ok. **8,5% w pojedynczym pomiarze**.

**Pytanie prowadzącego:** „Czemu nie zrobić zwykłego indeksu po `verification_status`?”

**Odpowiedź:** „W tym raporcie interesują nas tylko dwa statusy, a następnie grupujemy dane m.in. według pracownika. Indeks częściowy ogranicza liczbę indeksowanych wpisów i przechowuje dodatkowe kolumny do odczytu. Nie znaczy to, że zawsze wygra: trzeba sprawdzić plan i koszt jego utrzymania”.

### Jakiej odpowiedzi udzielić na pytanie „Jak dobraliście indeksy?”

> „Najpierw analizowaliśmy nasze `WHERE`, `JOIN` i powtarzane podzapytania. Dodaliśmy głównie B-tree po kluczach obcych, po których wyszukujemy wszystkie rekordy danego pracownika lub grafiku. Dla umów użyliśmy indeksu wielokolumnowego `(employee_id, start_date)`, bo łączymy równość z zakresem dat. Dla zmian dodaliśmy `(start_time)` pod warunki zakresowe. Dla wpisów wymagających weryfikacji zastosowaliśmy indeks częściowy i pokrywający z `INCLUDE`. Następnie porównaliśmy plany EXPLAIN i rzeczywiste czasy. Widzimy zarówno duży zysk w zapytaniu 8, jak i pogorszenie w zapytaniu 15”.

### Czy `CREATE INDEX IF NOT EXISTS` gwarantuje poprawny indeks?

Nie do końca. `IF NOT EXISTS` zapobiega błędowi przy kolizji **nazwy** indeksu, ale samo w sobie **nie potwierdza**, że zastany indeks ma dokładnie te same kolumny i definicję. Warto sprawdzić `pg_indexes`. W pliku wykonano `BEGIN` + `SET LOCAL search_path TO work_time, public` + instrukcje `CREATE INDEX` + `COMMIT`, co oznacza, że nazwy tabel bez prefiksu dotyczą naszego schematu `work_time` w tej transakcji.

**Jeszcze jedno:** Twój generator danych korzysta z `TRUNCATE`; `TRUNCATE` usuwa wiersze, ale **nie usuwa indeksów**. Jeżeli chcesz ponownie porównać wersje przed/po, musisz świadomie zarządzać dodatkowymi indeksami, a nie zakładać, że wygenerowanie danych je skasuje. Nie usuwaj indeksów wymuszających `PRIMARY KEY`/`UNIQUE`.

---

# 6. NASZE wyniki EXPLAIN — czego konkretnie dowiedliśmy?

Ta część jest opracowana na podstawie zapisanych planów `plans(1).json` oraz zapytań `05_explain(1).sql`. W pliku planów są oznaczenia **`no`** i **`yes`**, które traktujemy zgodnie z konwencją skryptu jako pomiar **przed** oraz **po** dodatkowym indeksowaniu. To **pojedyncze pomiary**, a nie średnie z wielu prób.

## 6.1. Porównanie wszystkich siedmiu zapytań raportowych

| Zapytanie | Przed indeksami | Po indeksach | Zmiana czasu | Najważniejsza obserwacja |
|---|---:|---:|---:|---|
| **7 — wykorzystanie stref** | 40,585 ms | 39,073 ms | ok. **3,7% szybciej** | Mała różnica; pojawił się dostęp do `Shift` przez indeks, ale większość pracy pozostaje |
| **8 — dostępność pracowników** | 11 924,489 ms | 140,901 ms | ok. **84,6× szybciej** | Bardzo duża korzyść z indeksów przy powtarzanych podzapytaniach |
| **9 — gotowość grafików** | 108,788 ms | 32,204 ms | ok. **3,38× szybciej** | Plan korzysta z nowych ścieżek dostępu, m.in. przy `Shift` |
| **10 — karta czasu pracy** | 167,831 ms | 50,874 ms | ok. **3,30× szybciej** | Indeks `ix_registration_employee` ogranicza koszt odczytu rejestracji |
| **14 — histogram odchyleń** | 291,917 ms | 311,830 ms | ok. **6,8% wolniej** | Duża część `Registration` i tak jest przeglądana |
| **15 — sekwencje zdarzeń** | 959,280 ms | 1 151,975 ms | ok. **20,1% wolniej** | Plan z indeksem i `Nested Loop` jest tutaj gorszy |
| **16 — kolejka weryfikacji** | 50,148 ms | 45,866 ms | ok. **8,5% szybciej** | Zauważalny, lecz umiarkowany zysk; użyto `ix_registration_pending` |

**Uwaga metodologiczna:** małe zmiany (np. 3,7% w zapytaniu 7) nie pozwalają po jednej próbie ogłosić trwałej poprawy. Rozsądnie powiedzieć: „w tym pomiarze było szybciej, ale wymaga to powtórzeń”.

## 6.2. Zapytanie 8 — najlepszy przykład DOBREGO indeksowania

**Co robi SQL?** Dla pracowników wybranego działu sprawdza, czy dana osoba może być przypisana na określony dzień. Analizuje m.in. `Contract`, `Absence`, `Availability`, `Assignment`, `Shift`.

**Przed indeksowaniem:** 11 924,489 ms (prawie **12 sekund**). W planie znajdują się powtarzane `Seq Scan`, m.in. na `Contract` wykonywany **1153 razy** oraz liczne odczyty `Absence` i `Availability`.

**Po indeksowaniu:** 140,901 ms. W planie pojawiają się m.in.:

- `Index Scan` na `Contract` przez `ix_contract_employee_start`;
- `Index Scan` na `Absence` przez `ix_absence_employee`;
- skany bitmapowe `Availability` przez `ix_availability_employee`;
- dodatkowe użycia indeksów dotyczących `Shift` i pracowników.

**Interpretacja:** dla wielu pracowników wykonywano podobne sprawdzenia. Bez indeksów PostgreSQL wielokrotnie przeszukiwał duże fragmenty tabel. Indeksy ułatwiły szybkie znalezienie danych powiązanych z konkretnym pracownikiem. Liczba powtórzeń nie musiała radykalnie spaść — **każde powtórzenie stało się znacznie tańsze**.

**Gotowa odpowiedź ustna:** „W zapytaniu 8 największy koszt wynikał z korelowanych podzapytań uruchamianych dla kolejnych pracowników. Po indeksowaniu dostęp do umów, nieobecności i dostępności zmienił się z wielokrotnych skanów sekwencyjnych na wyszukiwanie po indeksach. W naszym pomiarze czas spadł z około 12 sekund do 0,14 sekundy”.

## 6.3. Zapytanie 10 — indeksy pomagają przy dużej tabeli zdarzeń

**Co robi SQL?** Buduje kartę czasu pracy jednego pracownika za poprzedni miesiąc, licząc wejścia, wyjścia, przerwy i spóźnienia.

- **Przed:** 167,831 ms.
- **Po:** 50,874 ms (**3,30× szybciej**).

**Co zmieniło się w planie?** W wersji przed indeksowaniem występuje pełny `Seq Scan` na `Registration` obejmujący około **621 692 wiersze**, a po indeksowaniu pojawia się `Bitmap Index Scan` / `Bitmap Heap Scan` wykorzystujący `ix_registration_employee` dla wybranego pracownika. Inne fragmenty planu również korzystają z indeksów.

**Bufory (liczniki na poziomie całego planu):** `shared read` przed **10 188**, po **614**. To wskazuje znacznie mniejszą liczbę odczytów bloków do buforów PostgreSQL w tym pomiarze; nie utożsamiaj tego automatycznie z liczbą fizycznych odczytów SSD.

**Wniosek:** gdy potrzebujemy zdarzeń jednego pracownika, indeks po identyfikatorze pracownika może być znacznie bardziej opłacalny niż przeglądanie wszystkich zdarzeń.

## 6.4. Zapytanie 15 — najlepszy przykład ZŁEGO efektu indeksowania

**Co robi SQL?** Dla pracownika i zmiany skleja zdarzenia czasu pracy w kolejności chronologicznej (`string_agg(... ORDER BY event_time)`), a następnie ocenia poprawność całych sekwencji.

- **Przed:** 959,280 ms.
- **Po:** 1 151,975 ms (**około 20,1% wolniej**).

**Przed indeksowaniem:** plan używał `Seq Scan` na `Registration` oraz `Seq Scan` na `Shift`, a następnie `Hash Join`. Przetwarzał około **621 692 zdarzeń rejestracji**.

**Po indeksowaniu:** plan używał `Index Scan` na `Registration` (`ix_registration_employee`), `Nested Loop`, `Memoize` i dostępu do `Shift` przez `Shift_pkey`.

**Dlaczego zwolniło?** Zapytanie musi przetworzyć praktycznie wszystkie rejestracje, niezależnie od indeksu. W takim przypadku indeks nie redukuje liczby wierszy do przeczytania; może za to wymusić mniej korzystny sposób pobierania danych i łączenia tabel. W naszym pomiarze plan z indeksem wymagał bardzo wielu dostępów do buforów i był wolniejszy.

**Ważny niuans:** `Memoize` zmniejsza koszt powtarzanych odwołań, ale nie gwarantuje, że cały `Nested Loop` będzie szybszy od `Hash Join`.

**Gotowa odpowiedź ustna:** „Indeks nie zawsze pomaga. W zapytaniu 15 przetwarzamy prawie całą tabelę `Registration`. PostgreSQL po dodaniu indeksu wybrał `Index Scan` i `Nested Loop` zamiast `Seq Scan` i `Hash Join`. Ten plan był o około 20% wolniejszy w pojedynczym pomiarze. To pokazuje, że trzeba patrzeć na cały plan, a nie tylko cieszyć się z napisu `Index Scan`”.

## 6.5. Zapytanie 14 — dlaczego indeks niewiele dał?

**Co robi SQL?** Liczy histogram odchyleń czasu wejścia i wyjścia od planowanej zmiany z ostatnich 90 dni.

- **Przed:** 291,917 ms.
- **Po:** 311,830 ms.

Indeks `ix_shift_start_time` pomaga filtrować `Shift`, ale duża tabela `Registration` nadal jest czytana przez `Seq Scan`. To logiczne: samo filtrowanie `Shift` nie sprawi, że PostgreSQL automatycznie przeczyta tylko kilka rekordów `Registration`, jeśli i tak trzeba przetworzyć wiele zdarzeń.

**Nie mów:** „indeksy są bezużyteczne”.  
**Powiedz:** „Dla tego raportu dodatkowy indeks nie zapewnił lepszego planu całościowego, a w pojedynczym pomiarze czas nieco wzrósł. Warto rozważyć zmianę SQL, nie tylko indeks”.

## 6.6. Zapytania 7, 9 i 16 — też warto umieć wyjaśnić

**Zapytanie 7 — wykorzystanie stref:** liczy wykorzystanie stref na podstawie zmian i przydziałów. Po indeksowaniu `Shift` może być dostępny przez `ix_shift_start_time`, ale `Assignment` nadal jest intensywnie skanowany. Wynik 40,585 → 39,073 ms: mała zmiana, bez mocnej tezy o trwałym zysku.

**Zapytanie 9 — gotowość grafików:** agreguje obsadę zmian i wyszukuje pracowników bez przydziałów. Wynik 108,788 → 32,204 ms. Plan po indeksowaniu korzysta m.in. z `ix_shift_schedule` i innych indeksów, co pomaga przy wyszukiwaniu zmian należących do harmonogramów.

**Zapytanie 16 — kolejka do weryfikacji:** liczy zdarzenia `unverified`/`needs_explanation` przypisane do managerów. Wynik 50,148 → 45,866 ms. W planie po indeksowaniu jest `Index Only Scan` przez `ix_registration_pending`, ale wiele kosztów pozostaje przy złączeniach i agregacji.

## 6.7. Co te siedem przypadków pokazuje razem?

**Nie istnieje reguła „indeks = zawsze szybciej”.** Korzyści zależą od selektywności filtrów, rozmiaru tabel, typu złączeń, liczby powtórzeń i sposobu napisania zapytania. Różnice w wynikach trzeba **wyjaśniać planem**, a nie samą liczbą milisekund.

---

# 7. Alternatywne wersje zapytań — wymaganie nr 3

Prowadzący pyta: **„Czy można inaczej zdefiniować zapytania?”**. U nas są dwa znakomite eksperymenty.

## 7.1. Wariant A1 vs A2 — to samo pytanie, inny WHERE

Oba zapytania liczą zmiany zaplanowane **na jutro**.

### A1 — funkcja na kolumnie

```sql
SELECT COUNT(*)
FROM work_time."Shift" AS shift
WHERE CAST(shift.start_time AS DATE) = CURRENT_DATE + 1;
```

Problem: warunek przekształca `start_time` dla kolejnych wierszy. **Zwykły indeks B-tree na samej kolumnie `start_time` nie służy bezpośrednio do wyszukiwania po wartości `CAST(start_time AS DATE)`**. Istnieją indeksy na wyrażeniach, ale nie mamy takiego indeksu w rozpatrywanym planie.

### A2 — zakres po oryginalnej kolumnie

```sql
SELECT COUNT(*)
FROM work_time."Shift" AS shift
WHERE shift.start_time >= CURRENT_DATE + 1
  AND shift.start_time < CURRENT_DATE + 2;
```

Warunek znaczy: „od początku jutra do początku pojutrza, bez tego drugiego końca”. Dla naszego `TIMESTAMP WITHOUT TIME ZONE` obie wersje zliczają ten sam dzień w tych warunkach. Użycie **półotwartego przedziału** `>=` i `<` pomaga również uniknąć problemu z dokładnością ułamków sekundy.

### Wyniki z Twoich planów

| Sytuacja | A1 — `CAST(...)` | A2 — zakres |
|---|---:|---:|
| **Przed dodatkowym indeksowaniem** | 2,050 ms | 1,908 ms |
| **Po indeksowaniu** | 1,952 ms | **0,159 ms** |
| **Plan po indeksowaniu** | `Seq Scan` | `Index Only Scan` — `ix_shift_start_time` |

Po indeksowaniu:

- **A1** przeczytał tabelę `Shift` sekwencyjnie, zwrócił **72** wiersze i odrzucił **22 123** przez filtr; było **142 `shared hit`**.
- **A2** użył `ix_shift_start_time`, znalazł **72** rekordy, miał **`Heap Fetches: 0`** i **6 `shared hit`**.
- **A2 było około 12,3 razy szybsze** w tym pomiarze: 1,952 / 0,159.

**Bardzo ważny wniosek:** samo przepisanie A1 na A2 **przed dodatkowym indeksowaniem** nie dało dużego zysku (2,050 → 1,908 ms). Duża korzyść pojawiła się wtedy, gdy **odpowiednio zapisany warunek mógł wykorzystać istniejący indeks**. To najlepszy przykład współdziałania SQL i indeksów.

**Gotowa odpowiedź:** „A1 używa rzutowania na datę, przez co zwykły indeks po `start_time` nie jest bezpośrednio użyteczny. A2 zapisuje tę samą logikę jako zakres i PostgreSQL wybrał `Index Only Scan`. Uzyskaliśmy około 12-krotne przyspieszenie”.

## 7.2. Wariant B — uproszczenie zapytania 14

Oryginalne zapytanie 14 ma dwa dodatkowe podzapytania obliczające sumy oddzielnie z CTE `deviations`:

```sql
-- fragment oryginalnego raportu
COUNT(*) FILTER (WHERE event_type = 'work_start')
/
(SELECT COUNT(*) FROM deviations WHERE event_type = 'work_start')
```

Wariant B liczy udział procentowy za pomocą **funkcji okienkowej**, bez dodatkowych odczytów CTE dla mianowników:

```sql
-- fragment wariantu B
COUNT(*) FILTER (WHERE event_type = 'work_start')
/
SUM(COUNT(*) FILTER (WHERE event_type = 'work_start')) OVER ()
```

**Intuicja:** skoro i tak policzyliśmy liczności poszczególnych przedziałów histogramu, to zamiast ponownie przechodzić po danych pomocniczych, możemy obliczyć sumę tych liczności funkcją okienkową.

### Nasze czasy

| Sytuacja | Oryginalne zapytanie 14 | Wariant B |
|---|---:|---:|
| Przed indeksami | 291,917 ms | **102,530 ms** |
| Po indeksach | 311,830 ms | **126,385 ms** |

- Bez dodatkowych indeksów B był około **2,85× szybszy**.
- Po indeksach B był około **2,47× szybszy** od wersji oryginalnej.
- W planie B po indeksowaniu pojawiają się `WindowAgg` i agregacje równoległe, a plan oryginalny zawiera dodatkowe odczyty `CTE Scan` i operacje na danych tymczasowych.

**Wniosek:** czasami **zmiana samej konstrukcji SQL jest ważniejsza niż dokładanie indeksów**. Oczywiście dokładne proporcje zmieniają się między uruchomieniami, więc liczby z jednego pomiaru należy traktować orientacyjnie.

---

# 8. Jak poprawnie wykonać i obronić eksperyment?

Ta część przyda się, jeśli prowadzący zapyta: „Skąd wiecie, że indeks faktycznie pomógł?”.

## 8.1. Proponowana kolejność

1. Tworzymy tabele i **wypełniamy je danymi** — plan dla 10 pustych rekordów niewiele mówi o wydajności.
2. Zbieramy statystyki: `ANALYZE;`.
3. Uruchamiamy `EXPLAIN (ANALYZE, BUFFERS)` dla zapytań **bez dodatkowych indeksów** i zapisujemy wyniki.
4. Dodajemy **świadomie dobrane** indeksy.
5. Na **tych samych danych** uruchamiamy identyczne zapytania ponownie.
6. Porównujemy: czas, plan, `actual rows`, `loops`, `BUFFERS`, użyte indeksy.
7. Analizujemy także alternatywne wersje SQL (A1/A2, B).

**Uwaga do projektu:** komentarz w `05_explain.sql` zaleca wykonanie `ANALYZE` raz przed pierwszym pomiarem, a nie między zestawami „przed” i „po”, ponieważ ponowne próbkowanie może samo zmienić oszacowania. To sensowna kontrola dodatkowej zmiennej w eksperymencie. W normalnym działaniu bazy statystyki i tak powinny być aktualizowane regularnie.

## 8.2. Dlaczego jeden pomiar nie wystarcza?

Ponieważ wpływają na niego m.in.:

- cache PostgreSQL i systemu operacyjnego;
- inne procesy na komputerze;
- stopień rozgrzania indeksów i tabel w pamięci;
- równoległe wykonanie (`Workers Launched`);
- plan wybrany dla konkretnych statystyk;
- zakres dat zależny od `CURRENT_DATE` lub `LOCALTIMESTAMP`.

**Jak to poprawić:** wykonać każde zapytanie np. 5–10 razy w porównywalnych warunkach i przytoczyć **medianę**. Nie usuwać danych, nie uruchamiać ponownie generatora pomiędzy porównywanymi wariantami. Warto zapisać `SELECT version();`.

## 8.3. Co uznajemy za dobrą optymalizację?

Nie „w planie pojawił się jakiś indeks”, tylko:

- wynik SQL jest logicznie taki sam;
- powtarzane pomiary pokazują korzystniejszy czas lub zużycie zasobów;
- da się wytłumaczyć, **dlaczego plan jest lepszy**;
- koszt utrzymywania indeksu jest uzasadniony częstotliwością i wagą zapytań.

**Jeśli wynik się pogorszył, to też jest wynik eksperymentu.** W nauce baz danych ważne jest wyjaśnienie przyczyny, a nie wyprodukowanie samych „zielonych” liczb.

---

# 9. Jak pokazać to na żywo w DBeaver?

Masz lokalny PostgreSQL w Supabase i połączenie z DBeaver, więc możesz wszystko zademonstrować **bez przygotowywania dodatkowego formalnego sprawozdania**.

## 9.1. Ustaw właściwy schemat

W nowym edytorze SQL:

```sql
SET search_path TO work_time, public;
```

Lub używaj pełnych nazw `work_time."Shift"`, `work_time."Registration"` itd. Cudzysłowy są ważne, ponieważ w Twojej bazie nazwy tabel zapisano z wielkimi literami.

Możesz sprawdzić:

```sql
SELECT current_database(), current_schema(), version();
SHOW search_path;
```

## 9.2. Zobacz podstawowy EXPLAIN

Wklej:

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT COUNT(*)
FROM work_time."Shift"
WHERE start_time >= CURRENT_DATE + 1
  AND start_time < CURRENT_DATE + 2;
```

Wykonaj zapytanie w SQL Editor (często `Ctrl+Enter`). Wynik jest w tabeli rezultatów.

Jeżeli chcesz skorzystać z funkcji samego DBeaver, zaznacz **zwykły SELECT bez słowa EXPLAIN** i użyj opcji **Explain Execution Plan** z paska narzędzi lub menu (w wielu konfiguracjach skrót `Ctrl+Shift+E`; może zależeć od wersji i systemu). Darmowe DBeaver Community potrafi przedstawiać plany; bardziej rozbudowana grafika zależy od edycji.

## 9.3. Wizualizacja drzewa w PEV2

Jeśli diagram ma być czytelniejszy, uruchom:

```sql
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT COUNT(*)
FROM work_time."Shift"
WHERE start_time >= CURRENT_DATE + 1
  AND start_time < CURRENT_DATE + 2;
```

Skopiuj wynik JSON do **[PostgreSQL Explain Visualizer (PEV2)](https://explain.dalibo.com/)**. Zewnętrzna witryna nie powinna otrzymywać poufnych planów lub nazw danych; dla danych wrażliwych lepiej użyć narzędzia lokalnego. Nasz projekt dydaktyczny jest pod tym względem prostszy.

**Uwaga:** w `05_explain.sql` występują linie `\set` i `\echo`. To polecenia klienta **`psql`**, a nie zwykły SQL. Jeśli chcesz uruchamiać plik w DBeaver, usuń je w kopii albo uruchamiaj pojedyncze zapytania. W `psql` cały skrypt można wykonać przez `-f`.

## 9.4. Przydatne szybkie zapytania diagnostyczne

```sql
-- Liczba rekordów w tabeli zdarzeń
SELECT COUNT(*) FROM work_time."Registration";

-- Tabele w naszym schemacie
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'work_time'
  AND table_type = 'BASE TABLE'
ORDER BY table_name;

-- Pełne definicje indeksów
SELECT tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'work_time'
ORDER BY tablename, indexname;

-- Rozmiar i liczba skanów indeksu z liczników statystycznych
SELECT indexrelname,
       pg_size_pretty(pg_relation_size(indexrelid)) AS size,
       idx_scan
FROM pg_stat_user_indexes
WHERE schemaname = 'work_time'
ORDER BY indexrelname;
```

**Ważne o `idx_scan`:** to statystyka skanów indeksu od ostatniego resetu odpowiednich liczników, a **nie** „ile razy indeks został użyty w jednym EXPLAIN”. Jeśli prowadzący zapyta o konkretny raport, pokazuj przede wszystkim `Index Name` w jego planie.

---

# 10. Pytania prowadzącego — odpowiedzi prostym językiem

**1. Co to jest faza fizyczna projektowania bazy?**  
To przejście od logicznych tabel i relacji do konkretnej implementacji w DBMS: typów danych, ograniczeń, indeksów, sposobów dostępu i sprawdzenia wydajności zapytań.

**2. Co to jest `EXPLAIN`?**  
Polecenie PostgreSQL pokazujące plan wykonania zapytania: jak silnik zamierza odczytywać tabele, używać indeksów, łączyć i sortować dane.

**3. Jaka jest różnica między `EXPLAIN` a `EXPLAIN ANALYZE`?**  
Zwykły `EXPLAIN` pokazuje szacunki i nie wykonuje `SELECT` w celu uzyskania jego wyniku. `EXPLAIN ANALYZE` naprawdę uruchamia zapytanie i dodaje rzeczywiste czasy oraz liczby wierszy.

**4. Co daje `BUFFERS`?**  
Informuje, jak zapytanie korzystało z buforów danych i czy używało bloków tymczasowych. Pomaga lepiej zrozumieć koszt dostępu do danych, nie tylko sam czas.

**5. Czy `cost=100` oznacza 100 ms?**  
Nie. `cost` jest umowną miarą oszacowanego kosztu dla planera, a nie czasem.

**6. Co oznaczają `rows`, `actual rows`, `loops`?**  
`rows` to prognoza, `actual rows` to rzeczywiste wiersze danego węzła, a `loops` mówi, ile razy węzeł wykonywano. Przy wielu pętlach rzeczywiste liczby i czasy są zwykle wartościami na jedno wykonanie.

**7. Dlaczego `Seq Scan` nie zawsze jest błędem?**  
Bo gdy tabela jest mała albo potrzebujemy dużego odsetka rekordów, przeglądanie jej po kolei może być tańsze niż dostęp przez indeks.

**8. Czy `Index Scan` zawsze przyspiesza?**  
Nie. W naszym zapytaniu 15 po indeksowaniu plan był wolniejszy o ok. 20%. Indeks nie ograniczał liczby danych, które trzeba było przetworzyć, a zmienił sposób łączenia tabel.

**9. Skąd PostgreSQL wie, jaki plan wybrać?**  
Z modelu kosztów i statystyk tabel oraz kolumn, zbieranych m.in. przez `ANALYZE`.

**10. Po co robi się indeks?**  
Żeby szybciej odnaleźć pasujące rekordy lub pomóc w pewnych operacjach porządkowania/łączenia, zamiast każdorazowo czytać całą tabelę.

**11. Jakie są wady indeksów?**  
Miejsce na dysku, koszt utrzymania podczas zapisów, możliwość duplikacji i brak gwarancji przyspieszenia dla każdego zapytania.

**12. Czym różni się indeks od klucza obcego?**  
Klucz obcy pilnuje poprawności relacji między tabelami, indeks optymalizuje odczyty. FK nie zakłada automatycznie indeksu na kolumnie odwołującej się.

**13. Jaki rodzaj indeksu jest domyślny w PostgreSQL?**  
B-tree — dobry do równości, zakresów i wielu sortowań.

**14. Kiedy stosuje się GIN?**  
Najczęściej do danych z wieloma elementami wyszukiwalnymi w jednym polu, np. `jsonb`, tablic i wyszukiwania pełnotekstowego.

**15. Do czego nadaje się BRIN?**  
Do bardzo dużych tabel, w których wartości są uporządkowane fizycznie w podobny sposób jak ich wartości, np. rosnące daty w tabeli logów.

**16. Co daje indeks wielokolumnowy?**  
Może przyspieszyć zapytania filtrujące po kilku kolumnach; dla B-tree zwykle szczególnie ważne są warunki dotyczące pierwszych kolumn indeksu.

**17. Co to indeks częściowy?**  
Indeks na wybranym podzbiorze wierszy, np. tylko na wpisach wymagających weryfikacji. Jest mniejszy, ale pomaga tylko pasującym zapytaniom.

**18. Co to `Index Only Scan`?**  
Sposób wykonania, w którym PostgreSQL może odpowiedzieć na podstawie indeksu, z uwzględnieniem widoczności wierszy. W A2 po indeksowaniu `Heap Fetches = 0`.

**19. Co to `Nested Loop`?**  
Algorytm złączenia: dla kolejnych wierszy jednej strony szuka dopasowań po drugiej. Może być bardzo szybki z dobrym indeksem lub bardzo drogi przy wielu powtórzeniach.

**20. Co to `Hash Join`?**  
Algorytm złączenia używający tablicy haszującej. Przy dużych zbiorach i warunku równości bywa lepszy niż wielokrotny dostęp do pojedynczych wierszy.

**21. Co się zmieniło w zapytaniu 8?**  
Indeksy przyspieszyły wielokrotnie wykonywane podzapytania po pracownikach. Czas spadł z ok. 11,9 s do 0,141 s — około 84,6 razy.

**22. Dlaczego zapytanie 15 zwolniło?**  
Bo prawie wszystkie rejestracje trzeba było odczytać. Po indeksowaniu planner wybrał `Index Scan` i `Nested Loop` zamiast skanowania sekwencyjnego i `Hash Join`. Dla tego zadania plan był wolniejszy.

**23. Jak inaczej można napisać zapytanie?**  
Wariant A2 zastępuje `CAST(start_time AS DATE) = ...` przedziałem `start_time >= ... AND start_time < ...`, dzięki czemu łatwiej wykorzystać indeks na oryginalnej kolumnie. Wariant B zastępuje dodatkowe odczyty CTE agregacją okienkową.

**24. Dlaczego trzeba porównywać przed i po na tych samych danych?**  
Bo w przeciwnym razie nie wiemy, czy różnica wynika z indeksu, czy z innej liczby rekordów, rozkładu dat lub zmian w statystykach.

**25. Jak sprawdzić, czy PostgreSQL naprawdę użył indeksu?**  
W planie szukam `Index Scan`, `Index Only Scan` lub `Bitmap Index Scan` i konkretnego `Index Name`. Sama obecność indeksu w schemacie nie znaczy, że planner go wybrał.

**26. Czy Supabase ma inny EXPLAIN niż PostgreSQL?**  
Nie w tym sensie: lokalny Supabase uruchamia PostgreSQL, więc używamy **natywnego `EXPLAIN` PostgreSQL**. Supabase to otoczenie usług i interfejsów; DBeaver jest klientem SQL do tej samej bazy.

**27. Jaką specyfikę PostgreSQL warto wymienić?**  
Plan jest drzewem operatorów, pokazuje szacowane koszty oraz — przy `ANALYZE` — rzeczywiste czasy i wiersze. Widać różne metody skanowania, `Hash Join`/`Nested Loop`/`Merge Join`, użycie buforów, pracę równoległą i np. `Memoize`. PostgreSQL ma też kilka metod indeksowania, nie tylko B-tree.

**28. Czy wyniki z jednej próby są wystarczające?**  
Są dobrą demonstracją zmiany planu, ale do solidnej oceny wydajności powinno się wykonać powtórzenia i porównać np. medianę.

**29. Ile nowych indeksów jest w `04_indexes.sql` i jakiej są metody?**  
**9**, wszystkie domyślnie **B-tree**. Poza prostymi indeksami jest jeden wielokolumnowy oraz jeden częściowy z `INCLUDE`.

**30. Dlaczego tworzyliśmy indeksy na kluczach obcych?**  
Bo `FOREIGN KEY` sam nie tworzy indeksu po stronie odwołującej, a nasze raporty często wyszukują wszystkie rekordy danego pracownika albo grafiku.

**31. Dlaczego `(shift_id, employee_id)` nie zastępuje automatycznie `(employee_id)`?**  
W B-tree kolejność kolumn ma znaczenie. Gdy szukamy po samym `employee_id`, drugi składnik istniejącego indeksu nie musi efektywnie zawężać odczytu.

**32. Dlaczego indeks `Contract(employee_id, start_date)`, a nie odwrotnie?**  
Najpierw wyszukujemy jednego pracownika, potem ograniczamy jego umowy do zakresu dat. Równość na pierwszej kolumnie + zakres na drugiej zwykle dobrze współpracują z B-tree.

**33. Co dokładnie oznacza `INCLUDE`?**  
Dodatkowe kolumny są przechowywane w indeksie, ale nie są kolumnami klucza. Pozwala to niektórym zapytaniom uniknąć pobierania pełnych wierszy tabeli.

**34. Na czym polega `WHERE` w `CREATE INDEX`?**  
Tworzy indeks częściowy: obejmuje tylko rekordy spełniające ten warunek, u nas rejestracje oczekujące na weryfikację.

**35. Skąd wiadomo, czy indeks rzeczywiście pomógł?**  
Nie wystarczy, że indeks istnieje. Sprawdzamy jego nazwę w planie i porównujemy czas oraz odczyty całego zapytania; zapytanie 15 pokazuje, że może nawet pogorszyć wynik.

**36. Dlaczego `ix_assignment_employee` nie występuje we wszystkich zapytaniach wymienionych w jego komentarzu?**  
Komentarz opisuje zamierzone zastosowanie, ale ostateczny plan wybiera PostgreSQL. Zapisane plany pokazują jego użycie w zapytaniu 10; dla innych zapytań wybrano inne drogi dostępu.


---

# 11. Przykład krótkiej wypowiedzi na zaliczeniu (ok. 1–2 minuty)

> „Na zajęciach analizowaliśmy fazę fizyczną bazy danych w PostgreSQL uruchomionym lokalnie przez Supabase. Mamy schemat `work_time` z systemem ewidencji czasu pracy, a plany zapytań sprawdzaliśmy przez `EXPLAIN (ANALYZE, BUFFERS)`. `EXPLAIN` pokazuje, jakie operacje wybiera planer: na przykład `Seq Scan`, `Index Scan`, złączenia, sortowanie i agregację. `ANALYZE` umożliwia sprawdzenie rzeczywistych czasów i liczby wierszy, a `BUFFERS` pokazuje sposób korzystania z pamięci i odczytów bloków.
>
> Największe przyspieszenie mieliśmy w zapytaniu o dostępność pracowników: po dodaniu indeksów czas spadł z około 12 sekund do 0,14 sekundy, bo zamiast wielokrotnie skanować tabele umów i nieobecności, PostgreSQL szukał danych po indeksach. Ale w zapytaniu o sekwencje zdarzeń indeksowanie pogorszyło wynik — ponieważ trzeba było przeczytać prawie wszystkie rejestracje, plan `Index Scan` z `Nested Loop` okazał się wolniejszy od `Seq Scan` z `Hash Join`.
>
> Sprawdziliśmy też alternatywne wersje SQL. Zamiana `CAST(start_time AS DATE)` na warunek zakresowy pozwoliła wykorzystać indeks B-tree i uzyskać `Index Only Scan`. Wniosek jest taki, że dobre indeksowanie zależy od konkretnego zapytania, a poprawny zapis SQL i analiza całego planu są równie ważne jak samo dodanie indeksu”.

---

# 12. Ostatnia powtórka przed wejściem na zajęcia

Spróbuj na głos, bez czytania odpowiedzi:

- [ ] Wytłumaczę różnicę między `EXPLAIN`, `EXPLAIN ANALYZE` i samym `ANALYZE`.
- [ ] Wiem, dlaczego **`cost` nie jest wyrażony w ms**.
- [ ] Potrafię odczytać `rows`, `actual rows`, `loops`, `Execution Time` i `BUFFERS`.
- [ ] Wyjaśnię `Seq Scan`, `Index Scan`, `Index Only Scan`, `Nested Loop` i `Hash Join`.
- [ ] Wiem, że **PK i UNIQUE tworzą indeksy**, a **FK nie musi**.
- [ ] Znam co najmniej **B-tree, Hash, GIN, GiST, SP-GiST, BRIN** i po jednym zastosowaniu.
- [ ] Potrafię wskazać zalety **i wady** indeksowania.
- [ ] Opowiem, dlaczego **zapytanie 8 przyspieszyło 84,6×**.
- [ ] Opowiem, dlaczego **zapytanie 15 zwolniło o ok. 20%**.
- [ ] Pokażę na A1/A2, dlaczego **zapis warunku `WHERE` ma znaczenie**.
- [ ] Pokażę na zapytaniu 14/B, że **przepisanie SQL może być lepsze niż indeks**.
- [ ] Wiem, jak sprawdzić definicje indeksów przez `pg_indexes` i plan przez DBeaver.
- [ ] Potrafię uzasadnić **9 indeksów z `04_indexes.sql`**, zwłaszcza `(employee_id, start_date)` i częściowy `ix_registration_pending`.
- [ ] Potrafię wytłumaczyć, dlaczego istniejący `UNIQUE (shift_id, employee_id)` nie zastępuje indeksu `(employee_id)`.
- [ ] Potrafię powiedzieć, dlaczego pojedynczy pomiar nie jest idealnym dowodem.

**Jeżeli rozumiesz te punkty, masz przygotowanie do rozmowy o wszystkich trzech wymaganiach z zajęć.**

---

# Źródła i granice opracowania

**Materiały z Twojego projektu:**

1. `01_schema.sql` — struktura schematu `work_time`, m.in. `PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, tabele `Shift`, `Assignment`, `Registration`, `Employee`.
2. `05_explain(1).sql` — dokładne treści zapytań raportowych 7, 8, 9, 10, 14, 15 i 16 oraz wariantów A1, A2, B.
3. `plans(1).json` — 20 zapisanych planów wykonania z oznaczeniami `no` / `yes` i rzeczywistymi czasami; wszystkie liczbowe porównania w notatkach pochodzą z tego pliku.
4. **`04_indexes.sql` — pełne definicje 9 dodatkowych indeksów**, w tym indeksów na kluczach obcych, indeksu wielokolumnowego po umowie, indeksu po dacie zmiany oraz indeksu częściowego i pokrywającego dla kolejki weryfikacji.

**Ważne rozróżnienie:** `04_indexes.sql` mówi, jakie indeksy zostały zdefiniowane i jaki był zamysł ich doboru; `plans(1).json` mówi, **które z nich PostgreSQL rzeczywiście wykorzystał** w zapisanych uruchomieniach. To nie zawsze ta sama lista.

**Dokumentacja PostgreSQL (materiały do nauki i źródła techniczne):**

- [Using EXPLAIN](https://www.postgresql.org/docs/current/using-explain.html)
- [EXPLAIN — pełna składnia](https://www.postgresql.org/docs/current/sql-explain.html)
- [Index Types — B-tree, Hash, GiST, SP-GiST, GIN, BRIN](https://www.postgresql.org/docs/current/indexes-types.html)
- [Multicolumn Indexes](https://www.postgresql.org/docs/current/indexes-multicolumn.html)
- [Partial Indexes](https://www.postgresql.org/docs/current/indexes-partial.html)
- [Indexes on Expressions](https://www.postgresql.org/docs/current/indexes-expressional.html)
- [Index-Only Scans](https://www.postgresql.org/docs/current/indexes-index-only-scans.html)
- [ANALYZE i statystyki](https://www.postgresql.org/docs/current/sql-analyze.html)

**Ostateczna zasada do zapamiętania:** **nie oceniaj optymalizacji po tym, czy widać napis `Index Scan`; oceniaj ją po całym planie, rzeczywistych czasach, liczbie wierszy i obciążeniu bazy.**

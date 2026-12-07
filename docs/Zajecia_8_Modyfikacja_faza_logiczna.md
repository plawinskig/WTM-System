# Zajęcia 8 — Faza logiczna
## Modyfikacja projektu: dostępność w ramach umowy i wykrywanie nadgodzin

System ewidencji czasu pracy pracowników, PostgreSQL, schemat `work_time`.

Zakres zajęć 8 (wg wymagań kursu):

1. Aktualizacja diagramu obiektowo-związkowego do zmienionych wymagań.
2. Aktualizacja specyfikacji relacji i weryfikacja normalizacji schematu.
3. Weryfikacja i aktualizacja więzów integralności.

Skrypt `ALTER` przekształcający istniejącą bazę oraz aktualizacja raportów należą do zajęć 9. Fragmenty SQL w tym dokumencie są specyfikacją więzów, a nie skryptem migracji.

---

## 0. Opis modyfikacji

### 0.1. Skąd zmiana

W sprawozdaniu z zajęć 7 zaproponowaliśmy historię przynależności do zespołu (tabela `EmployeeTeamHistory`). Po omówieniu z prowadzącym zrezygnowaliśmy z niej. Zamiast tego modyfikujemy związek między **dostępnością** pracownika a jego **umową** (wraz z aneksami) i wprowadzamy **wykrywanie nadgodzin** względem warunków umowy.

Dziś deklaracja dostępności (`Availability`) wskazuje tylko pracownika. Baza nie wie, na podstawie której umowy pracownik jest dostępny, i nie pilnuje, czy w deklarowanym okresie w ogóle obowiązuje jakaś umowa. Jednocześnie w wymaganiu F35 obiecaliśmy zestawienie „potencjalnych przekroczeń planowanego czasu pracy”. Nie zapisaliśmy jednak, względem czego liczyć przekroczenie ani jaki jest dopuszczalny limit.

### 0.2. Nowe założenia

1. **Deklaracja dostępności dotyczy konkretnej umowy.** Pracownik może mieć jednocześnie kilka umów, np. umowę o pracę na 1/2 etatu i umowę zlecenia. Deklaracja „dostępny w sobotę 8:00–14:00” dotyczy wtedy pracy w ramach wskazanej umowy.
2. **Deklaracja mieści się w okresie obowiązywania umowy.** Nie można zadeklarować dostępności przed początkiem umowy ani po jej zakończeniu. Koniec umowy wyznacza zgodnie z F15 ostatni aneks, a jeśli aneksu nie ma, sama umowa.
3. **Warunki na dany dzień nadal wyznacza umowa albo ostatni obowiązujący aneks** (F15). Deklaracja wskazuje umowę, a nie aneks. Aneks obowiązujący w danym dniu wynika z daty.
4. **Nadgodziny wykrywamy względem wymiaru etatu z umowy lub aneksu.** Norma czasu pracy w okresie to `8 h × wymiar etatu × liczba dni roboczych`. Do dni roboczych liczymy dni od poniedziałku do piątku, pomijając dni wolne oddziału (`BranchDayOff`). Czas zaplanowany lub zarejestrowany ponad normę to przekroczenie. Jego roczną sumę porównujemy z **limitem nadgodzin** zapisanym w umowie lub aneksie.
5. **Rozliczanie nadgodzin i dodatków pozostaje poza zakresem.** System wskazuje przekroczenia, ale nie nalicza dodatków ani czasu wolnego za nadgodziny. Nie rozstrzyga też kwalifikacji prawnej. Np. przy niepełnym etacie część godzin ponad wymiar nie jest jeszcze nadgodzinami w rozumieniu Kodeksu pracy, a tę kwalifikację ocenia dział kadr.

### 0.3. Przykład

Anna Nowak ma umowę o pracę na 1/2 etatu z limitem 150 nadgodzin rocznie. W marcu oddział ma 21 dni roboczych, więc jej norma wynosi `8 h × 0,5 × 21 = 84 h`. Kierownik zaplanował jej 96 h, a zarejestrowany czas wyniósł 98 h.

| Wielkość | Wartość |
|---|---|
| Norma z umowy (marzec) | 84 h |
| Zaplanowano | 96 h → przekroczenie planowane 12 h |
| Zarejestrowano | 98 h → przekroczenie rzeczywiste 14 h |
| Suma przekroczeń od 1 stycznia (z marcem) | 41 h z limitu 150 h |

Od 1 kwietnia obowiązuje aneks: pełny etat i limit 150 h. Kwietniowa norma liczy się już z aneksu. Anna ma też umowę zlecenia bez limitu nadgodzin (`NULL`). Na kwiecień deklaruje dostępność w soboty w ramach umowy zlecenia, a nie umowy o pracę. Godzin z soboty nie dolicza się wtedy do normy etatu.

---

## 1. Zmiany w zakresie i wymaganiach funkcjonalnych

### 1.1. Zakres projektu (zmiana w rozdz. 1.3)

- **Dochodzi do zakresu:** wykrywanie przekroczeń wymiaru czasu pracy wynikającego z umowy i aneksów oraz porównywanie ich z limitem nadgodzin.
- **Nadal poza zakresem:** naliczanie wynagrodzeń, dodatków za nadgodziny i pracę w nocy oraz rozliczanie czasu wolnego za nadgodziny.
- **Usunięte z planów:** historia przynależności pracownika do zespołu, czyli propozycja z zajęć 7. Zmiana zespołu nadal działa według F11.

### 1.2. Zmienione wymagania

| ID | Wymaganie funkcjonalne (nowe brzmienie, zmiany pogrubione) |
|---|---|
| F15 | System umożliwia pracownikowi HR rejestrowanie umów oraz aneksów zmieniających warunki zatrudnienia. Umowa określa typ umowy, stanowisko, okres obowiązywania, wymiar etatu **oraz roczny limit nadgodzin (brak limitu oznacza, że nadgodziny nie są przewidziane)**. Aneks wskazuje umowę, datę, od której obowiązuje, oraz pełny zestaw zmienionych warunków (stanowisko, wymiar etatu, termin zakończenia, **limit nadgodzin**). Zapisanie aneksu nie usuwa wcześniejszych warunków. Warunki na wybrany dzień wyznacza ostatni aneks obowiązujący w tym dniu, a jeśli go nie ma, sama umowa. |
| F24 | System umożliwia uprawnionemu przełożonemu wprowadzenie lub zmianę deklaracji dostępności pracownika dla określonego przedziału czasu **w ramach wskazanej umowy tego pracownika. Przedział musi mieścić się w okresie obowiązywania umowy z uwzględnieniem aneksów.** System nie dopuszcza nakładających się deklaracji dla tej samej umowy **ani sprzecznych deklaracji (dostępny/niedostępny) tego samego pracownika w różnych umowach**. W przypadku kolizji nowo zgłoszonej niedostępności z istniejącym grafikiem wskazuje przydziały wymagające weryfikacji. |
| F25 | System umożliwia kierownikowi sprawdzenie możliwości przydzielenia pracownika do pracy w określonym terminie na podstawie warunków zatrudnienia wynikających z umowy i aneksów, deklaracji dostępności **złożonych w ramach umów obowiązujących w tym terminie**, nieobecności oraz istniejących przydziałów. System rozróżnia dostępność, niedostępność i brak deklaracji. **Dodatkowo informuje, czy przydział spowoduje przekroczenie normy wynikającej z wymiaru etatu.** |
| F35 | System umożliwia uprawnionym użytkownikom, w tym pracownikom księgowości, generowanie zestawień dotyczących zaplanowanego i zarejestrowanego czasu pracy, spóźnień, **przekroczeń wymiaru czasu pracy wynikającego z umowy i aneksów (F37)**, nieobecności oraz liczby pracowników przypisanych do stref. Zestawienia są przygotowywane dla wybranego okresu i zakresu organizacyjnego dostępnego użytkownikowi. |

### 1.3. Nowe wymaganie

| ID | Wymaganie funkcjonalne |
|---|---|
| F37 | System wyznacza dla pracownika i wybranego okresu normę czasu pracy jako iloczyn 8 godzin, wymiaru etatu obowiązującego w danym dniu (umowa lub ostatni aneks) oraz liczby dni roboczych, z pominięciem dni wolnych oddziału. System porównuje z normą czas zaplanowany w obowiązujących grafikach i czas wynikający z poprawnych rejestracji. Nadwyżkę wykazuje jako przekroczenie. Sumę przekroczeń od początku roku kalendarzowego porównuje z limitem nadgodzin obowiązującym w danym dniu i oznacza pracowników, którzy go przekroczyli lub nie mają limitu. Wyniki z niekompletnych rejestracji oznacza jako wymagające wyjaśnienia (jak w F32). |

---

## 2. Zaktualizowany diagram obiektowo-związkowy

### 2.1. Zmiana na diagramie

Na diagramie zmienia się jeden związek i atrybuty dwóch encji:

| Element | Przed | Po |
|---|---|---|
| Związek z Availability | Employee `1` — `declares` — `0..*` Availability | **Contract `1` — `covers` — `0..*` Availability** |
| Contract | etat, stanowisko, okres | + **limit nadgodzin** |
| Annex | pełny zestaw warunków po zmianie | + **limit nadgodzin** (należy do pełnego zestawu warunków) |

Pracownik nadal jest powiązany z dostępnością, ale pośrednio: Employee `1` — `owns` — `0..*` Contract `1` — `covers` — `0..*` Availability. Liczba encji pozostaje równa **21**. Nie dochodzi żadna nowa encja ani związek wiele-do-wielu, więc w modelu logicznym nadal mamy **24 relacje**.

### 2.2. Fragment diagramu przed i po zmianie

**Przed:**

```mermaid
erDiagram
    Employee ||--o{ Contract : owns
    Contract ||--o{ Annex : overrides
    Employee ||--o{ Availability : declares
    Account  ||--o{ Availability : enters
```

**Po:**

```mermaid
erDiagram
    Employee ||--o{ Contract : owns
    Contract ||--o{ Annex : overrides
    Contract ||--o{ Availability : covers
    Account  ||--o{ Availability : enters

    Contract {
        date start_date
        date end_date
        decimal employment_fraction
        int overtime_limit_hours "NOWY, opcjonalny"
    }
    Annex {
        date effective_from
        date end_date
        decimal employment_fraction
        int overtime_limit_hours "NOWY, opcjonalny"
    }
    Availability {
        int contract_id "NOWY FK, zamiast employee_id"
        timestamp available_from
        timestamp available_to
        boolean available
    }
```

### 2.3. Pełny diagram po modyfikacji

Krotności odpowiadają diagramowi z rozdz. 2 (`||` = dokładnie 1, `|o` = 0..1, `}|` = 1..*, `o{` = 0..*).

```mermaid
erDiagram
    Branch       }|--o{ DayOff       : applies
    Branch       ||--o{ Department   : identifies
    Branch       ||--o{ Zone         : identifies
    Department   ||--o{ Team         : organises
    Department   ||--o{ Schedule     : plans
    Schedule     ||--o{ Shift        : identifies
    Team         ||--o{ Employee     : comprises
    Employee     |o--o{ Employee     : manages

    Position     ||--o{ Contract     : specifies
    Position     ||--o{ Annex        : specifies
    ContractType ||--o{ Contract     : classifies
    Employee     ||--o{ Contract     : owns
    Contract     ||--o{ Annex        : overrides
    Contract     ||--o{ Availability : covers

    Employee     ||--o{ Assignment   : concerns
    Shift        ||--o{ Assignment   : concerns
    Zone         ||--o{ Assignment   : concerns

    Employee     ||--o| Account      : has
    Account      ||--o{ Availability : enters
    Account      |o--o{ Audit        : creates
    Account      }o--o{ Role         : has
    Role         }o--o{ Permission   : grants

    Employee     ||--o{ Absence      : concerns
    Account      ||--o{ Absence      : registers
    AbsenceType  ||--o{ Absence      : classifies

    Employee     ||--o{ Registration : concerns
    Account      ||--o{ Registration : enters
    Shift        |o--o{ Registration : concerns
```

### 2.4. Uzasadnienie kierunku związku

- **Contract → Availability, a nie Annex → Availability.** Aneks nie jest osobnym stosunkiem pracy, tylko zmianą warunków istniejącej umowy od wskazanej daty. Gdyby deklaracja wskazywała aneks, każdy nowy aneks wymagałby przepięcia deklaracji. Deklaracja z okresu przed aneksem musiałaby wskazywać umowę, a po nim aneks, czyli dwa różne typy obiektów. Aneks obowiązujący w danym dniu wyliczamy z umowy i daty.
- **Contract → Availability zamiast Employee → Availability.** Pracownik wynika jednoznacznie z umowy. Obu odwołań naraz nie zostawiamy, bo uzasadnia to sekcja 4.2.

---

## 3. Zaktualizowana specyfikacja relacji

Oznaczenia jak w rozdz. 3: PK – klucz główny, FK – klucz obcy, ZF – zależności funkcyjne (→), ZW – zależności wielowartościowe (↠). Numeracja relacji jak w rozdz. 3. W nawiasie podajemy nazwę tabeli SQL.

### 10. Umowa (`Contract`) — zmieniona

Schemat: Umowa(id_umowy, id_pracownika, id_typu_umowy, id_stanowiska, data_zawarcia, data_od, data_do, wymiar_etatu, **limit_nadgodzin**)
PK: id_umowy; FK: id_pracownika → Pracownik; id_typu_umowy → TypUmowy; id_stanowiska → Stanowisko.
ZF: id_umowy → id_pracownika, id_typu_umowy, id_stanowiska, data_zawarcia, data_od, data_do, wymiar_etatu, **limit_nadgodzin**. ZW: brak niezależnych nietrywialnych ZW.
Nowy atrybut: **limit_nadgodzin**, czyli roczna liczba godzin ponad normę dopuszczona warunkami umowy. Wartość pusta oznacza, że umowa nie przewiduje nadgodzin, np. umowa zlecenia lub o dzieło.

### 11. Aneks (`Annex`) — zmieniona

Schemat: Aneks(id_aneksu, id_umowy, nr_aneksu, data_podpisania, obowiazuje_od, id_stanowiska, wymiar_etatu, data_do, **limit_nadgodzin**)
PK: id_aneksu; FK: id_umowy → Umowa; id_stanowiska → Stanowisko.
ZF: id_aneksu → id_umowy, nr_aneksu, data_podpisania, obowiazuje_od, id_stanowiska, wymiar_etatu, data_do, **limit_nadgodzin**; (id_umowy, nr_aneksu) → id_aneksu; (id_umowy, obowiazuje_od) → id_aneksu. ZW: brak niezależnych nietrywialnych ZW.
Aneks zawiera pełny zestaw warunków po zmianie (F15), więc zawiera też limit nadgodzin, nawet jeśli limit się nie zmienił. ZF (id_umowy, obowiazuje_od) → id_aneksu wynika z istniejącego ograniczenia `uq_annex_effective_from`. W rozdz. 3 jej brakowało, więc teraz ją uzupełniamy.

### 15. Dostepnosc (`Availability`) — zmieniona

Schemat: Dostepnosc(id_dostepnosci, **id_umowy**, id_konta_wprowadzajacego, od_kiedy, do_kiedy, dostepny)
PK: id_dostepnosci; FK: **id_umowy → Umowa**; id_konta_wprowadzajacego → Konto.
ZF: id_dostepnosci → id_umowy, id_konta_wprowadzajacego, od_kiedy, do_kiedy, dostepny. ZW: brak niezależnych nietrywialnych ZW.
Usunięty atrybut: **id_pracownika**. Pracownika, którego dotyczy deklaracja, wyznacza umowa (Dostepnosc ⋈ Umowa). Dodatkowe reguły (okres w granicach umowy, brak nakładania się) opisujemy w sekcji 5, bo nie są zależnościami funkcyjnymi.

### Pozostałe relacje

Pozostałe 21 relacji (Pracownik, Konto, Rola, Uprawnienie, Oddzial, Dzial, Stanowisko, Zespol, Strefa, TypUmowy, Grafik, Zmiana, Nieobecnosc, TypNieobecnosci, Rejestracja, DzienWolny, Audyt, KontoRola, RolaUprawnienie, OddzialDzienWolny, Przydzial) pozostają bez zmian, zgodnie z rozdz. 3. Model nadal liczy **24 relacje**.

---

## 4. Weryfikacja normalizacji

Sprawdzamy trzy zmienione relacje. Pozostałe są w 3NF zgodnie z rozdz. 4 i modyfikacja ich nie dotyczy.

### 4.1. 1NF

Każdy atrybut przechowuje jedną wartość. limit_nadgodzin to pojedyncza liczba godzin rocznie. Nie zapisujemy listy limitów na kilka lat ani limitów miesięcznych w jednym polu. Gdy limit się zmienia, HR rejestruje aneks, a historia warunków powstaje z kolejnych wierszy Aneks, a nie z wielu wartości w jednym polu. Deklaracja dostępności wskazuje dokładnie jedną umowę. Deklaracja „dostępny w ramach obu umów” to dwa wiersze.

### 4.2. 2NF i 3NF

Wszystkie trzy relacje mają jednokolumnowy klucz główny, więc 2NF jest spełniona automatycznie, bo nie ma zależności od części klucza.

**Dostepnosc: dlaczego usuwamy id_pracownika.** Rozważmy wariant, w którym zostawiamy oba atrybuty:

> Dostepnosc'(id_dostepnosci, id_pracownika, id_umowy, id_konta_wprowadzajacego, od_kiedy, do_kiedy, dostepny)
> ZF: id_dostepnosci → id_umowy, **id_umowy → id_pracownika** (z relacji Umowa)

Powstaje zależność przechodnia id_dostepnosci → id_umowy → id_pracownika. id_pracownika jest atrybutem niekluczowym i zależy od innego atrybutu niekluczowego, co narusza 3NF. W praktyce prowadzi to do anomalii:

- **anomalia modyfikacji:** baza przyjmie wiersz, w którym id_pracownika = 7, a id_umowy wskazuje umowę pracownika 12. Złożony klucz obcy (id_umowy, id_pracownika) → Umowa (id_umowy, id_pracownika) zablokowałby taki wiersz, ale nie usunąłby redundancji. Każdy wiersz nadal powielałby informację z Umowa;
- **redundancja:** ten sam pracownik zapisany jest w Umowa i w każdej deklaracji złożonej w ramach tej umowy.

Dlatego id_pracownika usuwamy. Zapytania typu „deklaracje pracownika X” łączą Dostepnosc z Umowa po id_umowy. Jest to dodatkowe złączenie, ale po kluczu głównym Umowa i z indeksem po id_umowy w Dostepnosc (sekcja 5.3). Koszt tego złączenia zmierzymy na zajęciach 9, porównując plany EXPLAIN raportu nr 8.

**Dostepnosc: dlaczego nie zapisujemy id_aneksu.** Gdyby deklaracja zawierała dodatkowo obowiązujący aneks:

> R(id_dostepnosci, id_umowy, id_aneksu, od_kiedy, …)
> (id_umowy, od_kiedy) → id_aneksu (aneks obowiązujący w dniu od_kiedy, wynika z reguły F15)

id_aneksu byłby atrybutem wyliczalnym z innych atrybutów niekluczowych, a więc znowu zależnością przechodnią. Dodatkowo zapisana wartość przestaje być prawdziwa po zarejestrowaniu nowego aneksu z wcześniejszą datą obowiązywania. Deklaracja może też obejmować okres, w którym obowiązują dwa różne aneksy. Dlatego aneks wyliczamy w zapytaniach, tak jak w raporcie nr 3.

**Umowa i Aneks: limit_nadgodzin.** Limit zależy wyłącznie od klucza danej umowy lub aneksu. Nie wynika z typu umowy ani ze stanowiska, bo dwie umowy o pracę na tym samym stanowisku mogą mieć różne limity. Może je zmienić np. regulamin pracy lub indywidualne uzgodnienie. Nie ma więc zależności id_typu_umowy → limit_nadgodzin ani id_stanowiska → limit_nadgodzin, które wymagałyby przeniesienia limitu do TypUmowy lub Stanowisko. Powtórzenie limitu w aneksie nie jest redundancją w sensie 3NF. Aneks opisuje osobny fakt, czyli warunki od innej daty, i zgodnie z F15 zawiera ich pełny zestaw. Ten sam wzorzec mają wymiar_etatu i id_stanowiska.

**Normy czasu pracy nie przechowujemy.** Norma wynika z wymiaru etatu, kalendarza i dni wolnych oddziału (Dzial → Oddzial → OddzialDzienWolny). Zapisana np. w Umowa jako „miesięczna norma godzin” byłaby atrybutem wyliczalnym z innych danych. Po każdej zmianie aneksu lub kalendarza dni wolnych trzeba by ją aktualizować. Z tego samego powodu nie zapisujemy liczby nadgodzin, bo jest to wynik raportu F37.

### 4.3. BCNF

W relacji Aneks występują trzy klucze kandydujące: id_aneksu, (id_umowy, nr_aneksu) oraz (id_umowy, obowiazuje_od). Każda nietrywialna ZF ma po lewej stronie nadklucz, więc relacja jest w BCNF. Dostepnosc i Umowa mają po jednym kluczu kandydującym, a wszystkie ZF wychodzą z klucza, więc też są w BCNF.

### 4.4. Przykład zależności wielowartościowych

Analogicznie do przykładu z rozdz. 3 rozważmy jedną tabelę łączącą umowę z jej aneksami i deklaracjami:

> R(id_umowy, id_aneksu, id_dostepnosci)

Do jednej umowy należy wiele aneksów i niezależnie wiele deklaracji: id_umowy ↠ id_aneksu oraz id_umowy ↠ id_dostepnosci. Taka tabela musiałaby przechowywać wszystkie kombinacje. Przy 3 aneksach i 20 deklaracjach daje to 60 wierszy zamiast 23, co narusza 4NF. Po rozdzieleniu na Aneks(…, id_umowy, …) i Dostepnosc(…, id_umowy, …) każda z tych zależności jest reprezentowana osobno.

### 4.5. Wniosek

Po modyfikacji wszystkie 24 relacje nadal są w III postaci normalnej, a zmienione relacje także w BCNF. Usunięcie id_pracownika z Dostepnosc usuwa zależność przechodnią, która pojawiłaby się po dodaniu id_umowy. Normę i wynik nadgodzin wyliczamy zamiast je przechowywać.

---

## 5. Weryfikacja i aktualizacja więzów integralności

### 5.1. Przegląd istniejących więzów dotkniętych zmianą

| Więź / obiekt | Stan obecny | Po modyfikacji |
|---|---|---|
| FK `Availability.employee_id → Employee` | NO ACTION | **usunięty** razem z kolumną |
| `ix_availability_employee` (`sql/04_indexes.sql`) | indeks pod raport nr 8 | **usunięty**, zastępuje go indeks GiST z ograniczenia EXCLUDE (5.3) |
| `ck_availability_times` | `available_to > available_from` | **bez zmian**: nadal gwarantuje niepusty przedział, a dodatkowo jest warunkiem poprawności `tsrange` w EXCLUDE |
| `ck_contract_dates`, `ck_annex_dates` | koniec ≥ początek | bez zmian. Wyznaczają okres umowy, którego pilnuje nowy trigger (5.4) |
| `uq_annex_effective_from` | jeden aneks na umowę i datę | bez zmian. Gwarantuje, że „ostatni aneks obowiązujący w dniu” jest jednoznaczny, czego potrzebuje funkcja z 5.4 |
| FK `Annex.contract_id → Contract` | NO ACTION | bez zmian |

W rozdz. 8.5 F24 („brak zakazu nakładających się deklaracji”) został wskazany jako brak w DDL. Modyfikacja go uzupełnia (5.3 i 5.4).

### 5.2. Rodzaje więzów po modyfikacji

| Rodzaj | Realizacja SQL | Zastosowanie w modyfikacji |
|---|---|---|
| Integralność encji | PRIMARY KEY, NOT NULL | Bez zmian, `availability_id` nadal jest kluczem |
| Integralność referencyjna | FOREIGN KEY | **Nowy** `fk_availability_contract`: deklaracja wskazuje istniejącą umowę |
| Integralność dziedzinowa | CHECK, typ SMALLINT | **Nowe** `ck_contract_overtime_limit`, `ck_annex_overtime_limit` |
| Integralność wykluczająca | EXCLUDE (GiST) | **Nowe** `ex_availability_no_overlap`: brak nakładających się deklaracji w jednej umowie |
| Reguły międzytabelowe | funkcja + CONSTRAINT TRIGGER | **Nowe**: deklaracja w okresie umowy, brak sprzecznych deklaracji jednej osoby w różnych umowach |

### 5.3. Nowe więzy deklaratywne

**Klucz obcy do umowy.** Kolumna jest obowiązkowa, bo deklaracja bez umowy nie ma sensu. Działania referencyjne dobieramy tak samo jak dla `Contract.employee_id`: dane historyczne chronimy, zamiast usuwać je automatycznie.

```sql
ALTER TABLE "Availability"
    ADD COLUMN "contract_id" INTEGER NOT NULL,
    ADD CONSTRAINT "fk_availability_contract"
        FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id")
        ON DELETE RESTRICT ON UPDATE NO ACTION;
```

| Klucz obcy | ON DELETE | ON UPDATE | Uzasadnienie |
|---|---|---|---|
| Availability.contract_id → Contract | RESTRICT | NO ACTION | Umowy z deklaracjami dostępności nie można usunąć. Deklaracje są częścią historii planowania (F24, F28), a umów i tak się nie usuwa, bo ich koniec wyznacza data_do |

Rozważaliśmy też CASCADE, bo usunięcie umowy wprowadzonej przez pomyłkę usuwałoby jej deklaracje. Odrzuciliśmy go: pomyłkowa umowa nie powinna mieć deklaracji, a jeśli je ma, to ktoś planował na jej podstawie pracę i usunięcie powinno być świadomą decyzją.

**Limit nadgodzin.** Wartość pusta oznacza brak nadgodzin w umowie. Wartość niepusta musi być nieujemna. Górna granica 416 h wynika z art. 131 Kodeksu pracy: tygodniowy czas pracy łącznie z nadgodzinami nie może przekraczać przeciętnie 48 h, a więc 8 h nadgodzin tygodniowo × 52 tygodnie. Domyślny limit z art. 151 § 3 KP to 150 h rocznie i taką wartość generator będzie wstawiał dla umów o pracę.

```sql
ALTER TABLE "Contract"
    ADD COLUMN "overtime_limit_hours" SMALLINT,
    ADD CONSTRAINT "ck_contract_overtime_limit" CHECK (
        "overtime_limit_hours" IS NULL OR "overtime_limit_hours" BETWEEN 0 AND 416
    );

ALTER TABLE "Annex"
    ADD COLUMN "overtime_limit_hours" SMALLINT,
    ADD CONSTRAINT "ck_annex_overtime_limit" CHECK (
        "overtime_limit_hours" IS NULL OR "overtime_limit_hours" BETWEEN 0 AND 416
    );
```

Celowo nie dodajemy NOT NULL. Zgodnie z rozdz. 8.4 CHECK przepuszcza NULL, a tutaj NULL ma znaczenie biznesowe („brak nadgodzin”), tak jak `end_date IS NULL` w umowie oznacza umowę bezterminową.

**Brak nakładających się deklaracji w jednej umowie.** Tego warunku nie wyrazi ani CHECK, który widzi jeden wiersz, ani UNIQUE, który porównuje równość, a nie nakładanie się przedziałów. PostgreSQL ma do tego ograniczenie `EXCLUDE`. Dwa wiersze naruszają je, jeśli mają równe `contract_id` (`=`) i nakładające się przedziały (`&&`). Przedział `[)` (domknięty z lewej, otwarty z prawej) pozwala, żeby jedna deklaracja kończyła się o 14:00, a następna zaczynała o 14:00. Porównanie `=` na kolumnie całkowitej w indeksie GiST wymaga rozszerzenia `btree_gist`.

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

ALTER TABLE "Availability"
    ADD CONSTRAINT "ex_availability_no_overlap" EXCLUDE USING gist (
        "contract_id" WITH =,
        tsrange("available_from", "available_to", '[)') WITH &&
    );
```

Ograniczenie tworzy indeks GiST `(contract_id, tsrange)`. Obsłuży on też wyszukiwanie deklaracji umowy w danym dniu, więc osobny indeks po `contract_id` nie jest potrzebny. Przy zmianie deklaracji (F24) aplikacja aktualizuje istniejący wiersz albo w jednej transakcji usuwa stary i wstawia nowy.

### 5.4. Reguły międzytabelowe (triggery)

Dwie reguły wymagają odczytu innych wierszy lub tabel, więc zgodnie z rozdz. 8.5 realizujemy je funkcjami i triggerami. Używamy `CONSTRAINT TRIGGER … DEFERRABLE INITIALLY DEFERRED`: sprawdzenie odbywa się przy `COMMIT`, a nie po każdym poleceniu. Dzięki temu HR może w jednej transakcji skrócić umowę i poprawić jej deklaracje. Taki sam wzorzec „w jednej transakcji” zakładaliśmy w zajęciach 7.

**a) Deklaracja mieści się w okresie umowy.** Koniec umowy wyznacza `end_date` ostatniego aneksu (największe `effective_from`), a jeśli aneksu nie ma, `Contract.end_date`. NULL oznacza umowę bez daty końcowej. `end_date` jest datą włącznie, więc deklaracja może trwać do północy kończącej ostatni dzień.

```sql
-- Effective end of a contract: the latest annex decides, otherwise the contract itself.
CREATE FUNCTION "contract_effective_end"(p_contract_id INTEGER)
RETURNS DATE
LANGUAGE sql STABLE
AS $$
    SELECT COALESCE(
        (SELECT a."end_date" FROM "Annex" a
          WHERE a."contract_id" = p_contract_id
          ORDER BY a."effective_from" DESC
          LIMIT 1),
        CASE WHEN EXISTS (SELECT 1 FROM "Annex" a WHERE a."contract_id" = p_contract_id)
             THEN NULL                       -- latest annex is open-ended
             ELSE (SELECT c."end_date" FROM "Contract" c WHERE c."contract_id" = p_contract_id)
        END);
$$;

CREATE FUNCTION "check_availability_within_contract"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_contract_id INTEGER;
    v_bad_id      INTEGER;
BEGIN
    -- Shared by triggers on Availability, Contract and Annex; all three carry contract_id.
    IF TG_OP = 'DELETE' THEN
        v_contract_id := OLD."contract_id";
    ELSE
        v_contract_id := NEW."contract_id";
    END IF;

    SELECT av."availability_id" INTO v_bad_id
    FROM "Availability" av
    JOIN "Contract" c ON c."contract_id" = av."contract_id"
    WHERE av."contract_id" = v_contract_id
      AND (av."available_from" < c."start_date"
           OR av."available_to" > "contract_effective_end"(c."contract_id") + 1)
    LIMIT 1;

    IF v_bad_id IS NOT NULL THEN
        RAISE EXCEPTION 'Availability % lies outside the validity of contract %',
            v_bad_id, v_contract_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
END;
$$;
```

Jeśli `contract_effective_end` zwraca NULL, porównanie `available_to > NULL + 1` daje NULL, czyli warunek nie jest spełniony, więc umowa bezterminowa nie ogranicza końca deklaracji.

Funkcja sprawdza **wszystkie** deklaracje umowy, a nie tylko zmieniany wiersz. Dzięki temu ta sama funkcja obsługuje oba kierunki zmian:

| Trigger | Tabela i zdarzenie | Przypadek, który wyłapuje |
|---|---|---|
| `tr_availability_within_contract` | `Availability` INSERT, UPDATE | nowa lub zmieniona deklaracja poza okresem umowy |
| `tr_contract_keeps_availability` | `Contract` UPDATE OF start_date, end_date | przesunięcie początku lub skrócenie umowy, przez które istniejące deklaracje wypadają poza nią |
| `tr_annex_keeps_availability` | `Annex` INSERT, UPDATE, DELETE | nowy aneks ze wcześniejszym `end_date` (skrócenie), zmiana lub usunięcie aneksu |

```sql
CREATE CONSTRAINT TRIGGER "tr_availability_within_contract"
    AFTER INSERT OR UPDATE ON "Availability"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_contract"();

CREATE CONSTRAINT TRIGGER "tr_contract_keeps_availability"
    AFTER UPDATE OF "start_date", "end_date" ON "Contract"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_contract"();

CREATE CONSTRAINT TRIGGER "tr_annex_keeps_availability"
    AFTER INSERT OR UPDATE OR DELETE ON "Annex"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_contract"();
```

Wszystkie trzy triggery wywołują tę samą funkcję dla `contract_id` zmienianego wiersza. Przy `DELETE` na `Annex` funkcja bierze `OLD.contract_id`, bo `NEW` jest wtedy puste.

**b) Brak sprzecznych deklaracji jednej osoby w różnych umowach.** EXCLUDE z 5.3 działa w obrębie jednej umowy. Osoba z dwiema umowami nie może jednak w tej samej godzinie być „dostępna” w ramach jednej umowy i „niedostępna” w ramach drugiej. Takie dwa wiersze dałyby sprzeczną odpowiedź w raporcie nr 8. Nakładanie się deklaracji o tej samej wartości `available` w różnych umowach jest dozwolone: „dostępna w sobotę” w ramach etatu i zlecenia to nie sprzeczność.

```sql
CREATE FUNCTION "check_availability_no_contradiction"()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_employee_id INTEGER;
BEGIN
    SELECT c."employee_id" INTO v_employee_id
    FROM "Contract" c WHERE c."contract_id" = NEW."contract_id";

    -- Serialize declarations of one employee, otherwise two concurrent
    -- transactions could each insert one side of a contradiction.
    PERFORM 1 FROM "Employee" e WHERE e."employee_id" = v_employee_id FOR UPDATE;

    IF EXISTS (
        SELECT 1
        FROM "Availability" av
        JOIN "Contract" c ON c."contract_id" = av."contract_id"
        WHERE c."employee_id" = v_employee_id
          AND av."contract_id" <> NEW."contract_id"
          AND av."available" <> NEW."available"
          AND tsrange(av."available_from", av."available_to", '[)')
              && tsrange(NEW."available_from", NEW."available_to", '[)')
    ) THEN
        RAISE EXCEPTION 'Availability % contradicts another declaration of employee %',
            NEW."availability_id", v_employee_id
            USING ERRCODE = 'exclusion_violation';
    END IF;
    RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER "tr_availability_no_contradiction"
    AFTER INSERT OR UPDATE ON "Availability"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_no_contradiction"();
```

### 5.5. Reguła nadgodzin to logika raportu, nie więź

Przekroczenia normy i limitu (F37) **nie** wymuszamy w bazie ograniczeniem ani triggerem:

- wynik zależy od agregacji wielu wierszy (wszystkie zmiany lub rejestracje pracownika w roku, kalendarz dni wolnych, aneks obowiązujący w każdym dniu). Trigger przy każdym przydziale musiałby to wszystko przeliczać;
- przekroczenie nie jest błędem danych. Kierownik może świadomie zaplanować nadgodziny, a zarejestrowanego czasu pracy nie wolno odrzucić tylko dlatego, że przekracza normę. Zgodnie z F25 i F37 system **informuje** o przekroczeniu, a nie odmawia zapisu.

W bazie wymuszamy natomiast dane wejściowe tej reguły: wymiar etatu (`ck_contract_fraction`, `ck_annex_fraction`), poprawny limit (`ck_*_overtime_limit`) i jednoznaczność obowiązującego aneksu (`uq_annex_effective_from`).

### 5.6. Podsumowanie liczby więzów

| Rodzaj | Przed (rozdz. 8) | Po modyfikacji |
|---|---|---|
| Tabele | 24 | 24 |
| Nazwane CHECK | 16 | **18** (+ `ck_contract_overtime_limit`, `ck_annex_overtime_limit`) |
| Klucze obce z jawnie opisaną akcją | 10 | **11** (+ `fk_availability_contract`) |
| EXCLUDE | 0 | **1** (`ex_availability_no_overlap`) |
| Constraint triggery | 0 | **4** (1 × reguła b, 3 × reguła a) |
| Rozszerzenia | brak | `btree_gist` |

### 5.7. Proponowane przypadki testowe

Każdy test wykonujemy w transakcji zakończonej `ROLLBACK`, tak jak w `sql/02_integrity_tests.sql`. Triggery są odroczone, więc błąd z reguł a i b pojawi się przy `COMMIT` albo po `SET CONSTRAINTS ALL IMMEDIATE`.

| Test | Oczekiwany wynik |
|---|---|
| Deklaracja w ramach nieistniejącej umowy | Odrzucenie — `fk_availability_contract` |
| Deklaracja zaczynająca się przed `Contract.start_date` | Odrzucenie — `tr_availability_within_contract` |
| Deklaracja po dacie końca z ostatniego aneksu, choć przed `Contract.end_date` | Odrzucenie — koniec wyznacza aneks |
| Deklaracja w umowie bezterminowej, rok naprzód | Akceptacja |
| Skrócenie umowy aneksem, gdy istnieją deklaracje po nowej dacie końca | Odrzucenie — `tr_annex_keeps_availability` |
| Skrócenie umowy aneksem i poprawienie jej deklaracji w jednej transakcji | Akceptacja przy `COMMIT` (trigger odroczony) |
| Dwie deklaracje jednej umowy: 8:00–14:00 i 12:00–16:00 | Odrzucenie — `ex_availability_no_overlap` |
| Dwie deklaracje jednej umowy: 8:00–14:00 i 14:00–16:00 | Akceptacja (przedział `[)`) |
| Ta sama osoba: „dostępna” na etacie i „niedostępna” na zleceniu w tych samych godzinach | Odrzucenie — `tr_availability_no_contradiction` |
| Ta sama osoba: „dostępna” w obu umowach w tych samych godzinach | Akceptacja |
| `overtime_limit_hours = -1` albo `500` | Odrzucenie — `ck_contract_overtime_limit` / `ck_annex_overtime_limit` |
| `overtime_limit_hours = NULL` w umowie zlecenia | Akceptacja |
| Usunięcie umowy, która ma deklaracje dostępności | Odrzucenie — RESTRICT |

---

## 6. Wpływ na zajęcia 9

Poniższe zmiany wynikają z modyfikacji, ale ich wykonanie należy do zajęć 9:

1. **Migracja danych `Availability`.** Każdej istniejącej deklaracji przypisujemy umowę tego pracownika obowiązującą w dniu `available_from` (z uwzględnieniem aneksów). Deklaracje bez pasującej umowy oraz takie, które pasują do więcej niż jednej umowy, wypisujemy do raportu przed usunięciem `employee_id`. Dopiero potem ustawiamy `NOT NULL` i dodajemy EXCLUDE oraz triggery.
2. **Raport nr 8** (`sql/03_reports copy.sql`, od linii 231): deklaracje szukamy przez `Availability ⋈ Contract`, tylko wśród umów obowiązujących w `check_date`. Przy okazji poprawiamy błąd wykryty podczas tej weryfikacji: `has_contract` sprawdza `contract.end_date` bez aneksów, więc pracownik ze skróconą aneksem umową jest dziś pokazany jako dostępny.
3. **Raport o odsetku deklaracji na 30 dni** (`sql/03_reports copy.sql`, od linii 788): `DISTINCT employee_id` zastępujemy `DISTINCT contract.employee_id` po złączeniu z umową.
4. **Nowy raport nadgodzin (F37)** na bazie raportów nr 10 i 11 (czas planowany i zarejestrowany), z normą wyliczaną z etatu z dnia i dni wolnych oddziału.
5. **Indeksy:** usunięcie `ix_availability_employee` z `sql/04_indexes.sql` i porównanie planów EXPLAIN raportu nr 8 przed zmianą i po niej.
6. **Generator** (`generator/models.py`, klasa `Availability`; `generator/generate_data.py`, funkcja `add_availability`): deklaracje tworzone w ramach umowy obowiązującej danego dnia, a `overtime_limit_hours` = 150 dla umów o pracę i NULL dla pozostałych typów.

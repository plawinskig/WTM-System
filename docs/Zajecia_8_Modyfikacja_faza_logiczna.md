# Zajęcia 8 — Faza logiczna
## Modyfikacja projektu: dostępność w ramach umowy i aneksu, wymóg czasu pracy i nadgodziny

System ewidencji czasu pracy pracowników, PostgreSQL, schemat `work_time`.

Zakres zajęć 8 (wg wymagań kursu):

1. Aktualizacja diagramu obiektowo-związkowego do zmienionych wymagań.
2. Aktualizacja specyfikacji relacji i weryfikacja normalizacji schematu.
3. Weryfikacja i aktualizacja więzów integralności.

Modyfikację wprowadzamy od razu na istniejącej bazie z danymi z generatora. Robi to skrypt migracji `sql/06_modification_migration.sql`, opisany w sekcji 6. Fragmenty SQL w sekcji 5 są specyfikacją więzów i pochodzą z tego skryptu. Raporty i generator zostały dostosowane do nowego schematu, a raport pokrycia wymiaru etatu deklaracjami dostępności (F38) jest już gotowy. Na zajęcia 9 zostają raport nadgodzin (F37) i porównanie planów EXPLAIN.

---

## 0. Opis modyfikacji

### 0.1. Skąd zmiana

W sprawozdaniu z zajęć 7 zaproponowaliśmy historię przynależności do zespołu (tabela `EmployeeTeamHistory`). Po omówieniu z prowadzącym zrezygnowaliśmy z niej. Zamiast tego modyfikujemy związek między **dostępnością** pracownika a jego **umową i aneksami** i wprowadzamy **wykrywanie nadgodzin** względem warunków umowy. Deklaracja wskazuje warunki zatrudnienia, w ramach których została złożona: samą umowę albo jej aneks. Dzięki temu można śledzić, czy zadeklarowana dostępność pokrywa **wymóg czasu pracy** wynikający z wymiaru etatu tych warunków.

Dziś deklaracja dostępności (`Availability`) wskazuje tylko pracownika. Baza nie wie, na podstawie której umowy i których jej warunków pracownik jest dostępny. Nie pilnuje też, czy w deklarowanym okresie w ogóle obowiązuje jakaś umowa. Nie da się więc sprawdzić, czy pracownik deklaruje tyle dostępności, ile wymaga jego etat. Jednocześnie w wymaganiu F35 obiecaliśmy zestawienie „potencjalnych przekroczeń planowanego czasu pracy”. Nie zapisaliśmy jednak, względem czego liczyć przekroczenie ani jaki jest dopuszczalny limit.

### 0.2. Nowe założenia

1. **Deklaracja dostępności dotyczy konkretnej umowy.** Pracownik może mieć jednocześnie kilka umów, np. umowę o pracę na 1/2 etatu i umowę zlecenia. Deklaracja „dostępny w sobotę 8:00–14:00” dotyczy wtedy pracy w ramach wskazanej umowy.
2. **Deklaracja wskazuje też warunki tej umowy: samą umowę albo aneks.** Warunki umowy obowiązują od jej początku do dnia, od którego obowiązuje pierwszy aneks. Każdy aneks obowiązuje od swojej daty do dnia przed następnym aneksem albo do swojej daty końcowej (F15). Deklaracja z okresu aneksu wskazuje ten aneks, a deklaracja sprzed pierwszego aneksu nie wskazuje żadnego.
3. **Deklaracja mieści się w okresie obowiązywania wskazanych warunków**, a więc także w okresie umowy. Nie można zadeklarować dostępności przed początkiem umowy ani po jej zakończeniu. Deklarację, która obejmuje zmianę warunków, np. noc z 31 marca na 1 kwietnia, dzielimy na dwie. Gdy HR rejestruje aneks obejmujący okres z istniejącymi deklaracjami, w tej samej transakcji przepina je na nowy aneks.
4. **Wymóg czasu pracy liczymy z warunków wskazanych w deklaracji.** Wymagany czas w okresie to `8 h × wymiar etatu × liczba dni roboczych`, tak jak norma w pkt 5. Porównujemy go z dostępnością zadeklarowaną w ramach tych samych warunków. W jednym dniu liczymy najwyżej 8 h dostępności, bo tyle wynosi dobowa norma czasu pracy (art. 129 KP). Brakujące godziny system wykazuje (F38). Niespełniony wymóg nie jest błędem danych, tylko informacją dla kierownika.
5. **Nadgodziny wykrywamy względem wymiaru etatu z umowy lub aneksu.** Norma czasu pracy w okresie to `8 h × wymiar etatu × liczba dni roboczych`. Do dni roboczych liczymy dni od poniedziałku do piątku, pomijając dni wolne oddziału (`BranchDayOff`). Czas zaplanowany lub zarejestrowany ponad normę to przekroczenie. Jego roczną sumę porównujemy z **limitem nadgodzin** zapisanym w umowie lub aneksie.
6. **Rozliczanie nadgodzin i dodatków pozostaje poza zakresem.** System wskazuje przekroczenia, ale nie nalicza dodatków ani czasu wolnego za nadgodziny. Nie rozstrzyga też kwalifikacji prawnej. Np. przy niepełnym etacie część godzin ponad wymiar nie jest jeszcze nadgodzinami w rozumieniu Kodeksu pracy, a tę kwalifikację ocenia dział kadr.

### 0.3. Przykład

Anna Nowak ma umowę o pracę na 1/2 etatu z limitem 150 nadgodzin rocznie. W marcu oddział ma 21 dni roboczych, więc jej norma wynosi `8 h × 0,5 × 21 = 84 h`. Kierownik zaplanował jej 96 h, a zarejestrowany czas wyniósł 98 h.

| Wielkość | Wartość |
|---|---|
| Norma z umowy (marzec) | 84 h |
| Zaplanowano | 96 h → przekroczenie planowane 12 h |
| Zarejestrowano | 98 h → przekroczenie rzeczywiste 14 h |
| Suma przekroczeń od 1 stycznia (z marcem) | 41 h z limitu 150 h |

Od 1 kwietnia obowiązuje aneks nr 1: pełny etat i limit 150 h. Kwietniowa norma liczy się już z aneksu, a kwietniowe deklaracje w ramach umowy o pracę wskazują aneks nr 1. Anna ma też umowę zlecenia (0,2 etatu, bez limitu nadgodzin, `NULL`). Na kwiecień deklaruje dostępność w soboty w ramach umowy zlecenia, a nie umowy o pracę. Godzin z soboty nie dolicza się wtedy do wymogu ani normy etatu.

Wymóg czasu pracy w tygodniu 30 marca – 5 kwietnia, w którym zaczyna obowiązywać aneks (te same dane pokazuje `sql/07_modification_tests.sql`):

| Umowa i warunki | Dni robocze | Wymagane | Zadeklarowane | Wynik |
|---|---|---|---|---|
| Umowa o pracę, warunki umowy (1/2 etatu), 30–31 marca | 2 | 8 h | 8 h (2 × 8:00–12:00) | spełniony |
| Umowa o pracę, aneks nr 1 (pełny etat), 1–5 kwietnia | 3 | 24 h | 16 h (1.04 6:00–22:00 liczymy jako 8 h, 2.04 8 h) | brakuje 8 h |
| Umowa zlecenia (0,2 etatu), cały tydzień | 5 | 8 h | 6 h (sobota 4.04) | brakuje 2 h |

Jeden tydzień tej samej umowy daje dwa wiersze, bo każda deklaracja wskazuje warunki, z których liczy się jej wymóg.

---

## 1. Zmiany w zakresie i wymaganiach funkcjonalnych

### 1.1. Zakres projektu (zmiana w rozdz. 1.3)

- **Dochodzi do zakresu:** wykrywanie przekroczeń wymiaru czasu pracy wynikającego z umowy i aneksów oraz porównywanie ich z limitem nadgodzin, a także śledzenie, czy zadeklarowana dostępność pokrywa wymóg czasu pracy wynikający z warunków umowy lub aneksu.
- **Nadal poza zakresem:** naliczanie wynagrodzeń, dodatków za nadgodziny i pracę w nocy oraz rozliczanie czasu wolnego za nadgodziny.
- **Usunięte z planów:** historia przynależności pracownika do zespołu, czyli propozycja z zajęć 7. Zmiana zespołu nadal działa według F11.

### 1.2. Zmienione wymagania

| ID | Wymaganie funkcjonalne (nowe brzmienie, zmiany pogrubione) |
|---|---|
| F15 | System umożliwia pracownikowi HR rejestrowanie umów oraz aneksów zmieniających warunki zatrudnienia. Umowa określa typ umowy, stanowisko, okres obowiązywania, wymiar etatu **oraz roczny limit nadgodzin (brak limitu oznacza, że nadgodziny nie są przewidziane)**. Aneks wskazuje umowę, datę, od której obowiązuje, oraz pełny zestaw zmienionych warunków (stanowisko, wymiar etatu, termin zakończenia, **limit nadgodzin**). Zapisanie aneksu nie usuwa wcześniejszych warunków. Warunki na wybrany dzień wyznacza ostatni aneks obowiązujący w tym dniu, a jeśli go nie ma, sama umowa. |
| F24 | System umożliwia uprawnionemu przełożonemu wprowadzenie lub zmianę deklaracji dostępności pracownika dla określonego przedziału czasu **w ramach wskazanej umowy tego pracownika i jej warunków obowiązujących w tym przedziale: samej umowy albo aneksu. Przedział musi mieścić się w okresie obowiązywania wskazanych warunków. Po zarejestrowaniu aneksu deklaracje z okresu, który aneks obejmuje, muszą wskazywać ten aneks.** System nie dopuszcza nakładających się deklaracji dla tej samej umowy **ani sprzecznych deklaracji (dostępny/niedostępny) tego samego pracownika w różnych umowach**. W przypadku kolizji nowo zgłoszonej niedostępności z istniejącym grafikiem wskazuje przydziały wymagające weryfikacji. |
| F25 | System umożliwia kierownikowi sprawdzenie możliwości przydzielenia pracownika do pracy w określonym terminie na podstawie warunków zatrudnienia wynikających z umowy i aneksów, deklaracji dostępności **złożonych w ramach umów obowiązujących w tym terminie**, nieobecności oraz istniejących przydziałów. System rozróżnia dostępność, niedostępność i brak deklaracji. **Dodatkowo informuje, czy przydział spowoduje przekroczenie normy wynikającej z wymiaru etatu.** |
| F35 | System umożliwia uprawnionym użytkownikom, w tym pracownikom księgowości, generowanie zestawień dotyczących zaplanowanego i zarejestrowanego czasu pracy, spóźnień, **przekroczeń wymiaru czasu pracy wynikającego z umowy i aneksów (F37), pokrycia wymogu czasu pracy deklaracjami dostępności (F38)**, nieobecności oraz liczby pracowników przypisanych do stref. Zestawienia są przygotowywane dla wybranego okresu i zakresu organizacyjnego dostępnego użytkownikowi. |

### 1.3. Nowe wymagania

| ID | Wymaganie funkcjonalne |
|---|---|
| F37 | System wyznacza dla pracownika i wybranego okresu normę czasu pracy jako iloczyn 8 godzin, wymiaru etatu obowiązującego w danym dniu (umowa lub ostatni aneks) oraz liczby dni roboczych, z pominięciem dni wolnych oddziału. System porównuje z normą czas zaplanowany w obowiązujących grafikach i czas wynikający z poprawnych rejestracji. Nadwyżkę wykazuje jako przekroczenie. Sumę przekroczeń od początku roku kalendarzowego porównuje z limitem nadgodzin obowiązującym w danym dniu i oznacza pracowników, którzy go przekroczyli lub nie mają limitu. Wyniki z niekompletnych rejestracji oznacza jako wymagające wyjaśnienia (jak w F32). |
| F38 | System wyznacza dla każdych warunków zatrudnienia (umowy lub aneksu) obowiązujących w wybranym okresie wymagany czas pracy: iloczyn 8 godzin, wymiaru etatu z tych warunków i liczby dni roboczych z pominięciem dni wolnych oddziału. Porównuje go z czasem dostępności zadeklarowanej w ramach tych samych warunków, przy czym w jednym dniu liczy najwyżej 8 godzin. Wykazuje brakujące godziny i oznacza warunki, dla których wymóg jest spełniony. Okres, w którym zmieniły się warunki, dzieli na części według warunków. |

---

## 2. Zaktualizowany diagram obiektowo-związkowy

### 2.1. Zmiana na diagramie

Na diagramie jeden związek zastępujemy innym, dochodzi jeden nowy związek i zmieniają się atrybuty dwóch encji:

| Element | Przed | Po |
|---|---|---|
| Związek z Availability | Employee `1` — `declares` — `0..*` Availability | **Contract `1` — `covers` — `0..*` Availability** |
| Nowy związek | brak | **Annex `0..1` — `governs` — `0..*` Availability** |
| Contract | etat, stanowisko, okres | + **limit nadgodzin** |
| Annex | pełny zestaw warunków po zmianie | + **limit nadgodzin** (należy do pełnego zestawu warunków) |

Pracownik nadal jest powiązany z dostępnością, ale pośrednio: Employee `1` — `owns` — `0..*` Contract `1` — `covers` — `0..*` Availability. Krotność `0..1` po stronie Annex oznacza, że deklaracja sprzed pierwszego aneksu nie wskazuje żadnego aneksu i podlega warunkom samej umowy. Liczba encji pozostaje równa **21**. Nie dochodzi żadna nowa encja ani związek wiele-do-wielu, więc w modelu logicznym nadal mamy **24 relacje**.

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
    Annex    |o--o{ Availability : governs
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
        int annex_number "NOWY, opcjonalny, FK razem z contract_id"
        timestamp available_from
        timestamp available_to
        boolean available
    }
```

### 2.3. Pełny diagram po modyfikacji

Krotności i nazwy związków odpowiadają diagramowi z rozdz. 2. Pomarańczowe są encje ze zmienionymi atrybutami i nowe związki. Przerywana linia oznacza usunięty związek.

![Diagram obiektowo-związkowy po modyfikacji](Zajecia_8_diagram_ER.png)

Źródło diagramu: [`diagrams/erd_conceptual_after.dot`](diagrams/erd_conceptual_after.dot), renderowane poleceniem `dot -Tpng -Gdpi=110 docs/diagrams/erd_conceptual_after.dot -o docs/Zajecia_8_diagram_ER.png`.

Diagram relacji po modyfikacji, w tym samym stylu co `relational_diagram.png`, opisuje plik [`diagrams/relational_after.dbml`](diagrams/relational_after.dbml). Wystarczy wkleić go do dbdiagram.io. Zgodność schematu z modelem można też pokazać na żywej bazie: `sql/06_modification_migration.sql` przeprowadza migrację (sekcja 6), a `sql/07_modification_tests.sql` uruchamia przypadki testowe z sekcji 5.7.

### 2.4. Uzasadnienie związków

- **Contract → Availability i Annex → Availability.** Umowa to stosunek pracy, a aneks to zmiana jej warunków od wskazanej daty. Wymóg czasu pracy zależy od warunków, czyli od wymiaru etatu z umowy albo aneksu. Deklaracja wskazuje więc oba elementy: umowę zawsze, a aneks wtedy, gdy w deklarowanym okresie obowiązuje. Wtedy z samej deklaracji wiadomo, z jakiego etatu liczyć jej wymóg. Nie trzeba też wyliczać aneksu z dat w każdym zapytaniu.
- **Cena: przepinanie deklaracji przy nowym aneksie.** Aneks obejmujący okres z istniejącymi deklaracjami wymaga ich przepięcia w tej samej transakcji. Pilnuje tego odroczony trigger (5.4). Zmiana warunków nie zmienia więc wymogu deklaracji po cichu, tylko jest jawną operacją na deklaracjach.
- **Dlaczego umowa jest obowiązkowa, a aneks opcjonalny.** Deklaracja z okresu przed pierwszym aneksem nie ma aneksu do wskazania. Rozważaliśmy łuk wykluczający: albo id umowy, albo id aneksu. Wtedy pracownika i umowę deklaracji trzeba by wyznaczać dwiema różnymi ścieżkami złączeń, a ograniczenie EXCLUDE (5.3) i trigger sprzecznych deklaracji potrzebują umowy w każdym wierszu. Wskazanie aneksu numerem w ramach umowy (4.2) nie ma tego problemu.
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
Aneks zawiera pełny zestaw warunków po zmianie (F15), więc zawiera też limit nadgodzin, nawet jeśli limit się nie zmienił. ZF (id_umowy, obowiazuje_od) → id_aneksu wynika z istniejącego ograniczenia `uq_annex_effective_from`. W rozdz. 3 jej brakowało, więc teraz ją uzupełniamy. Na klucz kandydujący (id_umowy, nr_aneksu) wskazuje teraz klucz obcy z Dostepnosc.

### 15. Dostepnosc (`Availability`) — zmieniona

Schemat: Dostepnosc(id_dostepnosci, **id_umowy**, **nr_aneksu**, id_konta_wprowadzajacego, od_kiedy, do_kiedy, dostepny)
PK: id_dostepnosci; klucz kandydujący: (id_umowy, od_kiedy); FK: **id_umowy → Umowa**; **(id_umowy, nr_aneksu) → Aneks (id_umowy, nr_aneksu)**; id_konta_wprowadzajacego → Konto.
ZF: id_dostepnosci → id_umowy, nr_aneksu, id_konta_wprowadzajacego, od_kiedy, do_kiedy, dostepny; (id_umowy, od_kiedy) → id_dostepnosci. ZW: brak niezależnych nietrywialnych ZW.
Usunięty atrybut: **id_pracownika**. Pracownika, którego dotyczy deklaracja, wyznacza umowa (Dostepnosc ⋈ Umowa).
Nowy atrybut: **nr_aneksu**, czyli numer aneksu tej umowy, którego warunki obowiązują w deklarowanym okresie. Wartość pusta oznacza warunki samej umowy. Kluczem kandydującym jest (id_umowy, od_kiedy), bo ograniczenie EXCLUDE (5.3) nie pozwala na dwie deklaracje jednej umowy zaczynające się w tej samej chwili. Dodatkowe reguły (okres w granicach wskazanych warunków, brak nakładania się) opisujemy w sekcji 5, bo nie są zależnościami funkcyjnymi.

### Pozostałe relacje

Pozostałe 21 relacji (Pracownik, Konto, Rola, Uprawnienie, Oddzial, Dzial, Stanowisko, Zespol, Strefa, TypUmowy, Grafik, Zmiana, Nieobecnosc, TypNieobecnosci, Rejestracja, DzienWolny, Audyt, KontoRola, RolaUprawnienie, OddzialDzienWolny, Przydzial) pozostają bez zmian, zgodnie z rozdz. 3. Model nadal liczy **24 relacje**.

---

## 4. Weryfikacja normalizacji

Sprawdzamy trzy zmienione relacje. Pozostałe są w 3NF zgodnie z rozdz. 4 i modyfikacja ich nie dotyczy.

### 4.1. 1NF

Każdy atrybut przechowuje jedną wartość. limit_nadgodzin to pojedyncza liczba godzin rocznie. Nie zapisujemy listy limitów na kilka lat ani limitów miesięcznych w jednym polu. Gdy limit się zmienia, HR rejestruje aneks, a historia warunków powstaje z kolejnych wierszy Aneks, a nie z wielu wartości w jednym polu. Deklaracja dostępności wskazuje dokładnie jedną umowę i co najwyżej jeden aneks. Deklaracja „dostępny w ramach obu umów” to dwa wiersze, tak samo jak deklaracja obejmująca dzień zmiany warunków.

### 4.2. 2NF i 3NF

Wszystkie trzy relacje mają jednokolumnowy klucz główny. Aneks ma też złożone klucze kandydujące (id_umowy, nr_aneksu) i (id_umowy, obowiazuje_od), a Dostepnosc klucz (id_umowy, od_kiedy). Żaden atrybut niekluczowy nie zależy od samego id_umowy, samego nr_aneksu ani samej daty, więc 2NF jest spełniona.

**Dostepnosc: dlaczego usuwamy id_pracownika.** Rozważmy wariant, w którym zostawiamy oba atrybuty:

> Dostepnosc'(id_dostepnosci, id_pracownika, id_umowy, id_konta_wprowadzajacego, od_kiedy, do_kiedy, dostepny)
> ZF: id_dostepnosci → id_umowy, **id_umowy → id_pracownika** (z relacji Umowa)

Powstaje zależność przechodnia id_dostepnosci → id_umowy → id_pracownika. id_pracownika jest atrybutem niekluczowym i zależy od innego atrybutu niekluczowego, co narusza 3NF. W praktyce prowadzi to do anomalii:

- **anomalia modyfikacji:** baza przyjmie wiersz, w którym id_pracownika = 7, a id_umowy wskazuje umowę pracownika 12. Złożony klucz obcy (id_umowy, id_pracownika) → Umowa (id_umowy, id_pracownika) zablokowałby taki wiersz, ale nie usunąłby redundancji. Każdy wiersz nadal powielałby informację z Umowa;
- **redundancja:** ten sam pracownik zapisany jest w Umowa i w każdej deklaracji złożonej w ramach tej umowy.

Dlatego id_pracownika usuwamy. Zapytania typu „deklaracje pracownika X” łączą Dostepnosc z Umowa po id_umowy. Jest to dodatkowe złączenie, ale po kluczu głównym Umowa i z indeksem po id_umowy w Dostepnosc (sekcja 5.3). Koszt tego złączenia zmierzymy na zajęciach 9, porównując plany EXPLAIN raportu nr 8.

**Dostepnosc: dlaczego numer aneksu, a nie id_aneksu.** Aneks można wskazać na dwa sposoby. Pierwszy wariant to kolumna id_aneksu:

> Dostepnosc'(id_dostepnosci, id_umowy, id_aneksu, …)
> ZF: id_dostepnosci → id_aneksu, **id_aneksu → id_umowy** (z relacji Aneks)

Powstaje ta sama zależność przechodnia co przy id_pracownika. Usunięcie id_umowy nic nie da, bo deklaracja sprzed pierwszego aneksu nie ma id_aneksu, a umowę wskazywać musi. Wybieramy więc drugi wariant, czyli numer aneksu w ramach umowy:

> Dostepnosc(id_dostepnosci, id_umowy, nr_aneksu, …)
> FK: (id_umowy, nr_aneksu) → Aneks (id_umowy, nr_aneksu)

Sam nr_aneksu niczego nie wyznacza, bo aneks nr 1 ma wiele umów. Aneks identyfikuje dopiero para (id_umowy, nr_aneksu), która jest kluczem kandydującym Aneks. W Dostepnosc obie kolumny tworzą razem złożony klucz obcy, a żadna z nich nie zależy od drugiej. Nie ma więc zależności przechodniej. Złożony klucz obcy gwarantuje przy tym, że wskazany aneks należy do umowy deklaracji.

**Numer aneksu da się wyliczyć z dat.** Aneks obowiązujący w dniu od_kiedy wynika z reguły F15, więc zachodzi (id_umowy, od_kiedy) → nr_aneksu. Lewa strona jest kluczem kandydującym Dostepnosc (sekcja 3, relacja 15), więc ta ZF nie narusza 3NF ani BCNF. Przechowujemy jednak informację, którą można wyprowadzić z tabeli Aneks. Robimy to świadomie, bo deklaracja ma jawnie wskazywać warunki, z których liczy się jej wymóg czasu pracy (F38). Zgodność numeru z datami wymusza trigger (5.4). Nie przepuści on aneksu, który przejmuje okres istniejących deklaracji, dopóki nie zostaną przepięte, ani deklaracji obejmującej dzień zmiany warunków.

**Umowa i Aneks: limit_nadgodzin.** Limit zależy wyłącznie od klucza danej umowy lub aneksu. Nie wynika z typu umowy ani ze stanowiska, bo dwie umowy o pracę na tym samym stanowisku mogą mieć różne limity. Może je zmienić np. regulamin pracy lub indywidualne uzgodnienie. Nie ma więc zależności id_typu_umowy → limit_nadgodzin ani id_stanowiska → limit_nadgodzin, które wymagałyby przeniesienia limitu do TypUmowy lub Stanowisko. Powtórzenie limitu w aneksie nie jest redundancją w sensie 3NF. Aneks opisuje osobny fakt, czyli warunki od innej daty, i zgodnie z F15 zawiera ich pełny zestaw. Ten sam wzorzec mają wymiar_etatu i id_stanowiska.

**Normy czasu pracy nie przechowujemy.** Norma, a więc także wymóg czasu pracy z F38, wynika z wymiaru etatu, kalendarza i dni wolnych oddziału (Dzial → Oddzial → OddzialDzienWolny). Zapisana np. w Umowa jako „miesięczna norma godzin” byłaby atrybutem wyliczalnym z innych danych. Po każdej zmianie aneksu lub kalendarza dni wolnych trzeba by ją aktualizować. Z tego samego powodu nie zapisujemy liczby nadgodzin ani brakujących godzin dostępności, bo są to wyniki raportów F37 i F38.

### 4.3. BCNF

W relacji Aneks występują trzy klucze kandydujące: id_aneksu, (id_umowy, nr_aneksu) oraz (id_umowy, obowiazuje_od). Każda nietrywialna ZF ma po lewej stronie nadklucz, więc relacja jest w BCNF. Dostepnosc ma dwa klucze kandydujące, id_dostepnosci i (id_umowy, od_kiedy), a ZF (id_umowy, od_kiedy) → nr_aneksu wychodzi z klucza. Umowa ma jeden klucz kandydujący i wszystkie ZF wychodzą z niego. Obie relacje są więc w BCNF.

### 4.4. Przykład zależności wielowartościowych

Analogicznie do przykładu z rozdz. 3 rozważmy jedną tabelę łączącą pracownika z jego umowami i nieobecnościami:

> R(id_pracownika, id_umowy, id_nieobecnosci)

Pracownik ma wiele umów i niezależnie wiele nieobecności: id_pracownika ↠ id_umowy oraz id_pracownika ↠ id_nieobecnosci. Taka tabela musiałaby przechowywać wszystkie kombinacje. Przy 3 umowach i 20 nieobecnościach daje to 60 wierszy zamiast 23, co narusza 4NF. Po rozdzieleniu na Umowa(…, id_pracownika, …) i Nieobecnosc(…, id_pracownika, …) każda z tych zależności jest reprezentowana osobno.

Aneksy i deklaracje jednej umowy nie są już od siebie niezależne. Każda deklaracja wskazuje konkretny aneks albo warunki samej umowy, więc para (aneks, deklaracja) to fakt, a nie kombinacja do odtworzenia. Dlatego numer aneksu jest atrybutem Dostepnosc, a nie powodem do osobnej tabeli.

### 4.5. Wniosek

Po modyfikacji wszystkie 24 relacje nadal są w III postaci normalnej, a zmienione relacje także w BCNF. Usunięcie id_pracownika z Dostepnosc usuwa zależność przechodnią, która pojawiłaby się po dodaniu id_umowy. Aneks wskazujemy numerem w ramach umowy, a nie przez id_aneksu, więc nie powstaje nowa zależność przechodnia. Numer aneksu wynika co prawda z dat, ale przechowujemy go świadomie, a jego zgodność z datami wymusza trigger. Normę, wymóg czasu pracy i wynik nadgodzin wyliczamy zamiast je przechowywać.

---

## 5. Weryfikacja i aktualizacja więzów integralności

### 5.1. Przegląd istniejących więzów dotkniętych zmianą

| Więź / obiekt | Stan obecny | Po modyfikacji |
|---|---|---|
| FK `Availability.employee_id → Employee` | NO ACTION | **usunięty** razem z kolumną |
| `ix_availability_employee` (`sql/04_indexes.sql`) | indeks pod raport nr 8 | **usunięty**, zastępuje go indeks GiST z ograniczenia EXCLUDE (5.3) |
| `ck_availability_times` | `available_to > available_from` | **bez zmian**: nadal gwarantuje niepusty przedział, a dodatkowo jest warunkiem poprawności `tsrange` w EXCLUDE |
| `ck_contract_dates`, `ck_annex_dates` | koniec ≥ początek | bez zmian. Wyznaczają okres umowy, którego pilnuje nowy trigger (5.4) |
| `uq_annex_effective_from` | jeden aneks na umowę i datę | bez zmian. Gwarantuje, że „ostatni aneks obowiązujący w dniu” jest jednoznaczny, czego potrzebują widok i funkcja z 5.4 |
| `uq_annex_number` | jeden numer aneksu na umowę | bez zmian. Wskazuje na niego nowy klucz obcy `fk_availability_annex` (5.3) |
| FK `Annex.contract_id → Contract` | NO ACTION | bez zmian |

W rozdz. 8.5 F24 („brak zakazu nakładających się deklaracji”) został wskazany jako brak w DDL. Modyfikacja go uzupełnia (5.3 i 5.4).

### 5.2. Rodzaje więzów po modyfikacji

| Rodzaj | Realizacja SQL | Zastosowanie w modyfikacji |
|---|---|---|
| Integralność encji | PRIMARY KEY, NOT NULL | Bez zmian, `availability_id` nadal jest kluczem |
| Integralność referencyjna | FOREIGN KEY | **Nowe** `fk_availability_contract`: deklaracja wskazuje istniejącą umowę; `fk_availability_annex` (złożony): wskazany aneks istnieje i należy do tej umowy |
| Integralność dziedzinowa | CHECK, typ SMALLINT | **Nowe** `ck_contract_overtime_limit`, `ck_annex_overtime_limit` |
| Integralność wykluczająca | EXCLUDE (GiST) | **Nowe** `ex_availability_no_overlap`: brak nakładających się deklaracji w jednej umowie |
| Reguły międzytabelowe | widok, funkcja + CONSTRAINT TRIGGER | **Nowe**: deklaracja w okresie obowiązywania wskazanych warunków (umowy albo aneksu), brak sprzecznych deklaracji jednej osoby w różnych umowach |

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

**Klucz obcy do aneksu.** Kolumna `annex_number` jest opcjonalna, bo NULL oznacza warunki samej umowy. Klucz obcy jest złożony i wskazuje istniejące ograniczenie `uq_annex_number (contract_id, annex_number)`. Dzięki temu deklaracja nie może wskazać aneksu innej umowy. Przy `annex_number IS NULL` domyślne dopasowanie `MATCH SIMPLE` nie sprawdza klucza. Umowę sprawdza wtedy `fk_availability_contract`.

```sql
ALTER TABLE "Availability"
    ADD COLUMN "annex_number" INTEGER,
    ADD CONSTRAINT "fk_availability_annex"
        FOREIGN KEY ("contract_id", "annex_number") REFERENCES "Annex" ("contract_id", "annex_number")
        ON DELETE RESTRICT ON UPDATE NO ACTION;
```

| Klucz obcy | ON DELETE | ON UPDATE | Uzasadnienie |
|---|---|---|---|
| Availability.(contract_id, annex_number) → Annex | RESTRICT | NO ACTION | Aneksu, w ramach którego złożono deklaracje, nie można usunąć. Najpierw trzeba świadomie przepiąć jego deklaracje, np. na warunki umowy. Robi się to w jednej transakcji z usunięciem (5.7). Numery aneksów się nie zmieniają, więc ON UPDATE CASCADE nie jest potrzebne |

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
CREATE EXTENSION IF NOT EXISTS btree_gist SCHEMA public;

ALTER TABLE "Availability"
    ADD CONSTRAINT "ex_availability_no_overlap" EXCLUDE USING gist (
        "contract_id" WITH =,
        tsrange("available_from", "available_to", '[)') WITH &&
    );
```

Ograniczenie tworzy indeks GiST `(contract_id, tsrange)`. Obsłuży on też wyszukiwanie deklaracji umowy w danym dniu, więc osobny indeks po `contract_id` nie jest potrzebny. Przy zmianie deklaracji (F24) aplikacja aktualizuje istniejący wiersz albo w jednej transakcji usuwa stary i wstawia nowy.

### 5.4. Reguły międzytabelowe (triggery)

Dwie reguły wymagają odczytu innych wierszy lub tabel, więc zgodnie z rozdz. 8.5 realizujemy je funkcjami i triggerami. Używamy `CONSTRAINT TRIGGER … DEFERRABLE INITIALLY DEFERRED`: sprawdzenie odbywa się przy `COMMIT`, a nie po każdym poleceniu. Dzięki temu HR może w jednej transakcji skrócić umowę i poprawić jej deklaracje. Taki sam wzorzec „w jednej transakcji” zakładaliśmy w zajęciach 7.

Każda funkcja ma własne `SET search_path = work_time, public`. Triggery uruchamiają się także dla klientów, którzy używają nazw kwalifikowanych schematem i nie mają `work_time` w `search_path`. Tak działa np. generator: bez tej klauzuli funkcja nie znalazłaby tabeli `"Availability"`. Wyszło to dopiero przy uruchomieniu generatora na zmigrowanej bazie.

**a) Deklaracja mieści się w okresie obowiązywania wskazanych warunków.** Okresy obowiązywania warunków opisuje widok `contract_terms`, w którym każdy zestaw warunków ma jeden wiersz:

- warunki samej umowy (`annex_number` NULL) obowiązują od `start_date` do dnia, od którego obowiązuje pierwszy aneks, albo do `end_date` umowy;
- aneks obowiązuje od `effective_from` do dnia przed następnym aneksem albo do swojego `end_date`.

`valid_until` to pierwszy dzień, w którym warunki już nie obowiązują. Wartość NULL oznacza warunki bez końca. `LEAST` pomija NULL, więc brak następnego aneksu albo daty końcowej nie kończy warunków. `end_date` jest datą włącznie, więc deklaracja może trwać do północy kończącej ostatni dzień. Suma okresów wszystkich warunków umowy to okres umowy, którego koniec wyznacza zgodnie z F15 ostatni aneks. Ten koniec liczy też funkcja `contract_effective_end`. Używają jej migracja i raport nr 8.

```sql
CREATE VIEW "contract_terms" AS
SELECT c."contract_id",
       NULL::INTEGER AS "annex_number",
       c."start_date" AS "valid_from",
       LEAST(c."end_date" + 1,
             (SELECT MIN(a."effective_from") FROM "Annex" a
               WHERE a."contract_id" = c."contract_id")) AS "valid_until",
       c."position_id",
       c."employment_fraction",
       c."overtime_limit_hours"
FROM "Contract" c
UNION ALL
SELECT a."contract_id",
       a."annex_number",
       a."effective_from",
       LEAST(a."end_date" + 1,
             (SELECT MIN(n."effective_from") FROM "Annex" n
               WHERE n."contract_id" = a."contract_id"
                 AND n."effective_from" > a."effective_from")),
       a."position_id",
       a."employment_fraction",
       a."overtime_limit_hours"
FROM "Annex" a;

-- Effective end of a contract: the latest annex decides, otherwise the contract itself.
CREATE FUNCTION "contract_effective_end"(p_contract_id INTEGER)
RETURNS DATE
LANGUAGE sql STABLE
SET search_path = work_time, public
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

CREATE FUNCTION "check_availability_within_terms"()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = work_time, public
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
    JOIN "contract_terms" t
      ON t."contract_id" = av."contract_id"
     AND t."annex_number" IS NOT DISTINCT FROM av."annex_number"
    WHERE av."contract_id" = v_contract_id
      AND NOT tsrange(t."valid_from", t."valid_until", '[)')
              @> tsrange(av."available_from", av."available_to", '[)')
    LIMIT 1;

    IF v_bad_id IS NOT NULL THEN
        RAISE EXCEPTION 'Availability % lies outside the validity of the terms it points to (contract %)',
            v_bad_id, v_contract_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
END;
$$;
```

`IS NOT DISTINCT FROM` łączy deklarację bez aneksu z wierszem warunków umowy, w którym `annex_number` też jest NULL. Zwykłe `=` dałoby dla dwóch wartości NULL wynik NULL. Operator `@>` sprawdza, czy przedział warunków zawiera przedział deklaracji. Przedział z górną granicą NULL jest nieograniczony, więc warunki bez końca nie ograniczają końca deklaracji.

Funkcja sprawdza **wszystkie** deklaracje umowy, a nie tylko zmieniany wiersz. Dzięki temu ta sama funkcja obsługuje oba kierunki zmian:

| Trigger | Tabela i zdarzenie | Przypadek, który wyłapuje |
|---|---|---|
| `tr_availability_within_terms` | `Availability` INSERT, UPDATE | nowa lub zmieniona deklaracja poza okresem wskazanych warunków, np. w ramach warunków umowy po dacie aneksu albo obejmująca dzień zmiany warunków |
| `tr_contract_keeps_availability` | `Contract` UPDATE OF start_date, end_date | przesunięcie początku lub skrócenie umowy, przez które istniejące deklaracje wypadają poza warunki |
| `tr_annex_keeps_availability` | `Annex` INSERT, UPDATE, DELETE | nowy aneks, który przejmuje okres deklaracji wskazujących poprzednie warunki albo skraca umowę, oraz zmiana dat aneksu. Usunięcie aneksu z deklaracjami blokuje wcześniej RESTRICT |

```sql
CREATE CONSTRAINT TRIGGER "tr_availability_within_terms"
    AFTER INSERT OR UPDATE ON "Availability"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_terms"();

CREATE CONSTRAINT TRIGGER "tr_contract_keeps_availability"
    AFTER UPDATE OF "start_date", "end_date" ON "Contract"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_terms"();

CREATE CONSTRAINT TRIGGER "tr_annex_keeps_availability"
    AFTER INSERT OR UPDATE OR DELETE ON "Annex"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_terms"();
```

Odroczenie do `COMMIT` jest tu konieczne. Rejestracja aneksu i przepięcie deklaracji z jego okresu to dwa polecenia. Po pierwszym z nich deklaracje chwilowo wskazują nieaktualne warunki.

Wszystkie trzy triggery wywołują tę samą funkcję dla `contract_id` zmienianego wiersza. Przy `DELETE` na `Annex` funkcja bierze `OLD.contract_id`, bo `NEW` jest wtedy puste.

**b) Brak sprzecznych deklaracji jednej osoby w różnych umowach.** EXCLUDE z 5.3 działa w obrębie jednej umowy. Osoba z dwiema umowami nie może jednak w tej samej godzinie być „dostępna” w ramach jednej umowy i „niedostępna” w ramach drugiej. Takie dwa wiersze dałyby sprzeczną odpowiedź w raporcie nr 8. Nakładanie się deklaracji o tej samej wartości `available` w różnych umowach jest dozwolone: „dostępna w sobotę” w ramach etatu i zlecenia to nie sprzeczność.

```sql
CREATE FUNCTION "check_availability_no_contradiction"()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = work_time, public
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

### 5.5. Reguły nadgodzin i wymogu czasu pracy to logika raportów, nie więzy

Przekroczenia normy i limitu (F37) ani niespełnionego wymogu czasu pracy (F38) **nie** wymuszamy w bazie ograniczeniem ani triggerem:

- wynik zależy od agregacji wielu wierszy (wszystkie zmiany lub rejestracje pracownika w roku, kalendarz dni wolnych, aneks obowiązujący w każdym dniu). Trigger przy każdym przydziale musiałby to wszystko przeliczać;
- przekroczenie nie jest błędem danych. Kierownik może świadomie zaplanować nadgodziny, a zarejestrowanego czasu pracy nie wolno odrzucić tylko dlatego, że przekracza normę. Zgodnie z F25 i F37 system **informuje** o przekroczeniu, a nie odmawia zapisu.

- deklaracje dostępności składa się na bieżąco, np. tydzień po tygodniu. Brak części deklaracji w danym momencie to normalny stan, a nie błąd. Dlatego F38 jest zestawieniem dla wybranego okresu.

W bazie wymuszamy natomiast dane wejściowe tych reguł: wymiar etatu (`ck_contract_fraction`, `ck_annex_fraction`), poprawny limit (`ck_*_overtime_limit`), jednoznaczność obowiązującego aneksu (`uq_annex_effective_from`) i zgodność warunków wskazanych w deklaracji z jej datami (5.4).

**Wymóg czasu pracy (F38).** Liczy go funkcja `availability_requirement(p_first_day, p_last_day)` z migracji. Dla każdego zestawu warunków z `contract_terms`, który obowiązuje w okresie, zwraca jeden wiersz:

| Kolumna | Znaczenie |
|---|---|
| `contract_id`, `annex_number`, `employee_id` | warunki (umowa albo aneks) i pracownik |
| `first_day`, `last_day` | część okresu, w której te warunki obowiązują |
| `employment_fraction`, `working_days` | wymiar etatu z warunków; dni od poniedziałku do piątku bez dni wolnych oddziału pracownika |
| `required_hours` | `8 × employment_fraction × working_days` |
| `declared_hours` | godziny deklaracji „dostępny” wskazujących te warunki, najwyżej 8 h dziennie |
| `missing_hours` | `required_hours − declared_hours`, nie mniej niż 0; wartość 0 oznacza spełniony wymóg |

Deklaracje łączymy z warunkami po (`contract_id`, `annex_number`), czyli po kolumnach zapisanych w deklaracji, bez wyliczania aneksu z dat. Godziny deklaracji w danym dniu szuka indeks GiST ograniczenia EXCLUDE (`contract_id`, `tsrange`). Nieobecności nie obniżają wymogu, to uproszczenie. Z funkcji korzysta raport „Czy deklaracje dostępności pokrywają wymiar etatu w bieżącym miesiącu (F38)” w `sql/03_reports copy.sql` i pokaz w `sql/07_modification_tests.sql`.

### 5.6. Podsumowanie liczby więzów

| Rodzaj | Przed (rozdz. 8) | Po modyfikacji |
|---|---|---|
| Tabele | 24 | 24 |
| Nazwane CHECK | 16 | **18** (+ `ck_contract_overtime_limit`, `ck_annex_overtime_limit`) |
| Klucze obce z jawnie opisaną akcją | 10 | **12** (+ `fk_availability_contract`, `fk_availability_annex`) |
| EXCLUDE | 0 | **1** (`ex_availability_no_overlap`) |
| Constraint triggery | 0 | **4** (1 × reguła b, 3 × reguła a) |
| Widoki | 0 | **1** (`contract_terms`) |
| Funkcje | 0 | **4** (`contract_effective_end`, `availability_requirement` i 2 funkcje triggerów) |
| Rozszerzenia | brak | `btree_gist` |

### 5.7. Proponowane przypadki testowe

Testy są zaimplementowane w `sql/07_modification_tests.sql`. Każdy przypadek wypisuje `NOTICE: OK: …` albo `FAIL: …`, a całość jest wycofywana instrukcją `ROLLBACK`, tak jak w `sql/02_integrity_tests.sql`. Triggery są odroczone, więc skrypt po każdym przypadku wykonuje `SET CONSTRAINTS ALL IMMEDIATE`. Wyjątkiem jest test „w jednej transakcji”, w którym sprawdzenie następuje dopiero po obu poleceniach. Skrypt zawiera 24 przypadki: te z tabeli poniżej i kilka granicznych, np. deklarację do północy ostatniego dnia aneksu. Przed testami pokazuje deklaracje testowe razem z warunkami, które wskazują, i wymóg czasu pracy z przykładu 0.3. Na PostgreSQL 17 wszystkie przypadki dały oczekiwany wynik.

| Test | Oczekiwany wynik |
|---|---|
| Deklaracja w ramach nieistniejącej umowy | Odrzucenie — `fk_availability_contract` |
| Deklaracja zaczynająca się przed `Contract.start_date` | Odrzucenie — `tr_availability_within_terms` |
| Deklaracja w ramach aneksu po jego dacie końca, choć przed `Contract.end_date` | Odrzucenie — koniec wyznacza aneks |
| Deklaracja w umowie bezterminowej, rok naprzód | Akceptacja |
| Deklaracja w ramach warunków umowy po dacie, od której obowiązuje aneks | Odrzucenie — `tr_availability_within_terms` |
| Deklaracja w ramach aneksu przed datą, od której obowiązuje | Odrzucenie — `tr_availability_within_terms` |
| Deklaracja obejmująca dzień zmiany warunków (31.03 20:00 – 1.04 6:00) | Odrzucenie — trzeba ją podzielić na dwie |
| Deklaracja wskazująca aneks, którego umowa nie ma | Odrzucenie — `fk_availability_annex` |
| Nowy aneks skraca umowę, a deklaracja poprzedniego aneksu zostaje po nowej dacie końca | Odrzucenie — `tr_annex_keeps_availability` |
| Nowy aneks skraca umowę, a deklaracja zostaje usunięta w tej samej transakcji | Akceptacja przy `COMMIT` (trigger odroczony) |
| Nowy aneks przejmuje lipiec, a lipcowa deklaracja zostaje na niego przepięta w tej samej transakcji | Akceptacja przy `COMMIT` |
| Usunięcie aneksu, który ma deklaracje | Odrzucenie — RESTRICT (`fk_availability_annex`) |
| Usunięcie aneksu po przepięciu jego deklaracji na warunki umowy w tej samej transakcji | Akceptacja przy `COMMIT` |
| Dwie deklaracje jednej umowy: 8:00–14:00 i 12:00–16:00 | Odrzucenie — `ex_availability_no_overlap` |
| Dwie deklaracje jednej umowy: 8:00–14:00 i 14:00–16:00 | Akceptacja (przedział `[)`) |
| Ta sama osoba: „dostępna” na etacie i „niedostępna” na zleceniu w tych samych godzinach | Odrzucenie — `tr_availability_no_contradiction` |
| Ta sama osoba: „dostępna” w obu umowach w tych samych godzinach | Akceptacja |
| `overtime_limit_hours = -1` albo `500` | Odrzucenie — `ck_contract_overtime_limit` / `ck_annex_overtime_limit` |
| `overtime_limit_hours = NULL` w umowie zlecenia | Akceptacja |
| Usunięcie umowy, która ma deklaracje dostępności | Odrzucenie — RESTRICT |

---

## 6. Migracja istniejącej bazy

### 6.1. Skrypt i sposób uruchomienia

Migrację wykonuje `sql/06_modification_migration.sql` w jednej transakcji. Skrypt działa na bazie utworzonej z `01_schema.sql`, zarówno pustej, jak i wypełnionej generatorem. Kroki:

1. Sprawdza, czy migracja nie była już wykonana. Jeśli `Availability.employee_id` nie istnieje, kończy się błędem.
2. Dodaje `overtime_limit_hours` do Contract i Annex. Umowy o pracę (typy „Umowa o pracę …”) dostają ustawowe 150 h, pozostałe NULL, a aneks kopiuje limit swojej umowy, bo zawiera pełny zestaw warunków (F15).
3. Każdej deklaracji przypisuje umowę jej pracownika, która obowiązuje przez cały deklarowany okres (koniec umowy z uwzględnieniem aneksów). Jeśli któraś deklaracja pasuje do więcej niż jednej umowy, migracja się zatrzymuje i trzeba ją przypisać ręcznie.
4. Deklaracje bez pasującej umowy zapisuje w Audit (F36), a potem je usuwa. Zapis zawiera `operation_type = 'DELETE'`, `object_type = 'Availability'`, cały wiersz jako JSON w `value_before` i powód w `change_reason`.
5. Każdej deklaracji przypisuje aneks, którego warunki obejmują cały deklarowany okres (`annex_number`). Deklaracje sprzed pierwszego aneksu zostają przy warunkach umowy. Jeśli któraś deklaracja obejmuje dwa zestawy warunków, migracja się zatrzymuje i trzeba ją ręcznie podzielić w dniu zmiany warunków.
6. Usuwa `employee_id` (razem z jego kluczem obcym i indeksem `ix_availability_employee`), ustawia `contract_id NOT NULL` oraz dodaje klucze obce, EXCLUDE, widok, funkcje i triggery z sekcji 5.
7. Sprawdza zmigrowane dane tymi samymi regułami co triggery, bo triggery działają dopiero dla przyszłych zmian. Wszystkie liczniki muszą wynosić 0.

Z parametrem `-v dry_run=1` skrypt wykonuje wszystko i wypisuje raport, ale kończy się `ROLLBACK`. Pozwala to sprawdzić skutki migracji, zanim baza się zmieni. Przed właściwą migracją robimy kopię schematu poleceniem `pg_dump -n work_time`. Kopię przywracamy w jednej transakcji: `DROP SCHEMA work_time CASCADE` plus odtworzenie dumpa. W VS Code wszystko to jest pod przyciskami (zob. `Zajecia_8_scenariusz_prezentacji.md`).

### 6.2. Wyniki na naszej bazie

Dane z generatora, stan z 7 grudnia 2026 r. Te same liczby wypisuje przebieg próbny.

| Element | Wynik |
|---|---|
| Deklaracje dostępności przed migracją | 8708 |
| Przypisane do umowy | **8478** (4314 pracowników); każda pasuje do dokładnie jednej umowy |
| Bez pasującej umowy, usunięte i zapisane w Audit | **230** (152 pracowników) |
| W ramach warunków aneksu | **1322** (651 umów) |
| W ramach warunków samej umowy | 7156 (3734 umowy) |
| Obejmujące dwa zestawy warunków (do podziału) | 0 |
| Umowy o pracę z limitem 150 h | 15 590 |
| Umowy zlecenia bez limitu (NULL) | 535 |
| Aneksy z limitem skopiowanym z umowy | 870 |
| Weryfikacja: deklaracje poza okresem wskazanych warunków / sprzeczne deklaracje | 0 / 0 |

Wszystkie 230 usuniętych deklaracji leżą **przed początkiem pierwszej umowy** pracownika. Generator wpisywał dostępność losowo wybranym dniom, nie sprawdzając, czy pracownik jest już zatrudniony. Nowe więzy wykryły więc rzeczywistą niespójność danych testowych, której stary schemat nie zauważał. Generator został poprawiony (6.3), więc nowe dane już takich wierszy nie mają. Żadna deklaracja nie obejmuje dnia zmiany warunków, bo generator zapisuje deklaracje w godzinach 6:00–22:00 jednego dnia, a aneks zaczyna obowiązywać od północy.

### 6.3. Dostosowane skrypty i generator

| Plik | Zmiana |
|---|---|
| `sql/03_reports copy.sql`, raport nr 8 | Deklaracje szukane przez `Availability ⋈ Contract`. `has_contract` liczy koniec umowy funkcją `contract_effective_end`, co naprawia wykryty błąd: wcześniej pracownik z umową skróconą aneksem był pokazywany jako dostępny |
| `sql/03_reports copy.sql`, odsetek deklaracji na 30 dni | `DISTINCT contract.employee_id` po złączeniu z umową |
| `sql/03_reports copy.sql`, nowy raport F38 | Pokrycie wymiaru etatu deklaracjami w bieżącym miesiącu dla pracowników największego działu, z funkcji `availability_requirement`. Umowa zmieniona aneksem w trakcie miesiąca daje dwa wiersze |
| `sql/07_modification_tests.sql` | Deklaracje testowe wskazują aneks, pokaz wymogu czasu pracy z przykładu 0.3, 24 przypadki testowe |
| `sql/05_explain.sql` | To samo zapytanie 8 co w raportach. Pomiary w `sql/EXPLAIN.md` dotyczą stanu sprzed modyfikacji |
| `sql/04_indexes.sql` | Usunięty `ix_availability_employee`. Zastępują go `ix_contract_employee_start` i indeks GiST ograniczenia EXCLUDE |
| `generator/check_data.sql` | Kontrola kolizji przydziałów z niedostępnością przez umowę |
| `generator/models.py`, `generate_data.py` | `Availability.contract_id` i `annex_number` (aneks obowiązujący w dniu deklaracji), `overtime_limit_hours` w umowie i aneksie (150 h dla umów o pracę), deklaracje tylko w dniach objętych umową |

Nowa baza od zera: `01_schema.sql` → `06_modification_migration.sql` (na pustej bazie tylko dodaje kolumny i więzy) → generator → `04_indexes.sql`. Tę ścieżkę sprawdziliśmy na osobnej bazie PostgreSQL 17. Generator wypełnił zmigrowany schemat (ok. 1,1 mln rekordów, w tym 8740 deklaracji, z czego 1334 w ramach aneksu), a `check_data.sql`, raporty i testy z `07` przeszły bez błędów.

Generator zapisuje 0–3 deklaracji na pracownika, każdą na jeden dzień. Na tych danych raport F38 pokazuje więc niespełniony wymóg prawie u wszystkich. Oba wyniki, spełniony i niespełniony, widać na danych testowych z `07`.

### 6.4. Na zajęcia 9

1. **Raport nadgodzin (F37)** na bazie raportów nr 10 i 11 (czas planowany i zarejestrowany), z normą wyliczaną z etatu obowiązującego w danym dniu i dni wolnych oddziału.
2. **Porównanie planów EXPLAIN raportu nr 8** przed migracją i po niej. Sprawdzi, ile kosztuje dodatkowe złączenie z Contract (sekcja 4.2).

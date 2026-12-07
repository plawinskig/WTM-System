# Zajęcia 8: scenariusz prezentacji (ok. 8 minut)

Materiał: [Zajecia_8_Modyfikacja_faza_logiczna.md](Zajecia_8_Modyfikacja_faza_logiczna.md). Do pokazania na ekranie: diagram [Zajecia_8_diagram_ER.png](Zajecia_8_diagram_ER.png), diagram relacji z dbdiagram.io, VS Code z przyciskami na pasku stanu oraz DBeaver.

Modyfikację pokazujemy jako **migrację naszej bazy `ewidencja_czasu_pracy`** z danymi z generatora. Nie używamy osobnej bazy demo.

## Przyciski w VS Code

Wszystkie polecenia są podpięte pod przyciski na **pasku stanu na dole okna VS Code**. Obsługuje je rozszerzenie **Task Buttons** (`spencerwmiles.vscode-task-buttons`):

| Przycisk | Co robi |
|---|---|
| **Zaj8: migracja – próba** | Wykonuje całą migrację z raportem (ile deklaracji przypisano do umów, ile usunięto, ile wskazuje aneks, weryfikacja), a na końcu `ROLLBACK`. Baza się nie zmienia, więc można klikać dowolnie wiele razy |
| **Zaj8: migracja** (żółty) | Pyta o potwierdzenie, robi kopię schematu do `backups/`, potem wykonuje migrację z `COMMIT`. Drugie uruchomienie skrypt odrzuci, bo migracja jest już zrobiona |
| **Zaj8: testy więzów** | Pokazuje wyniki migracji na prawdziwych danych, wymóg czasu pracy na przykładzie Anny i uruchamia 24 testy więzów. Na końcu `ROLLBACK`, więc dane testowe znikają. Działa tylko po migracji |
| **Zaj8: więcej** | Menu z trzema poleceniami: **Kopia zapasowa** (`pg_dump` do `backups/`), **Przywróć najnowszą kopię** (cofa migrację, pyta o potwierdzenie) i **Diagram ER** (renderuje PNG z pliku `.dot`) |

Potwierdzenie pojawia się u góry okna jako lista „nie / tak”. Domyślnie wybrane jest „nie”.

Jeśli przycisków nie widać, uruchom `Ctrl+Shift+P` → **Developer: Reload Window**. Przyciski są zdefiniowane w `.vscode/tasks.json` i `.vscode/settings.json`, a katalog `.vscode/` jest w `.gitignore`. Kto sklonuje repo, nie dostanie ich automatycznie: musi skopiować oba pliki albo użyć komend z bloku poniżej. Kopie w `backups/` też są poza gitem.

<details>
<summary>Te same polecenia w terminalu (bez VS Code)</summary>

```bash
# Zaj8: migracja – próba
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -v dry_run=1 -U projektowaniebazdanych -d ewidencja_czasu_pracy < sql/06_modification_migration.sql

# Kopia zapasowa (przycisk „Zaj8: migracja” robi ją sam)
mkdir -p backups
docker compose exec -T postgres pg_dump -U projektowaniebazdanych -d ewidencja_czasu_pracy -n work_time --no-owner > backups/ewidencja_$(date +%Y%m%d_%H%M%S).sql

# Zaj8: migracja
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U projektowaniebazdanych -d ewidencja_czasu_pracy < sql/06_modification_migration.sql

# Zaj8: testy więzów
docker compose exec -T postgres psql -X -U projektowaniebazdanych -d ewidencja_czasu_pracy < sql/07_modification_tests.sql

# Przywróć najnowszą kopię (jedna transakcja: albo całość, albo nic)
F=$(ls -t backups/*.sql | head -1)
{ echo 'DROP SCHEMA IF EXISTS work_time CASCADE;'; cat "$F"; } | docker compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 --single-transaction -U projektowaniebazdanych -d ewidencja_czasu_pracy > /dev/null
```

</details>

## Przygotowanie (przed zajęciami)

1. Kliknij **Zaj8: migracja – próba**. Raport ma pokazać 8478 deklaracji przypisanych do umów, 230 do usunięcia, 1322 deklaracje w ramach aneksu i same zera w weryfikacji, a na końcu `DRY RUN: rolling back`.
2. Przećwicz cały pokaz: **Zaj8: migracja** → **Zaj8: testy więzów** (24 linie `OK`, żadnej `FAIL`) → **Zaj8: więcej → Przywróć najnowszą kopię**. Po przywróceniu baza wraca do stanu sprzed migracji, więc na zajęciach możecie wykonać migrację od nowa.
3. **Uwaga:** przywracanie bierze **najnowszą** kopię z `backups/`. Jeśli po migracji klikniecie „Kopia zapasowa”, najnowsza kopia będzie już po migracji. Przed pokazem nie róbcie więc ręcznych kopii po migracji.
4. W terminalu VS Code ustaw większą czcionkę (`Ctrl+=` albo ustawienie `terminal.integrated.fontSize`). Na rzutniku drobny tekst jest nieczytelny.
5. **Diagram relacji:** wklej [diagrams/relational_after.dbml](diagrams/relational_after.dbml) do dbdiagram.io, ułóż tabele i wyeksportuj PNG. Zmienione tabele mają pomarańczowy nagłówek.
6. **DBeaver:** połączenie z `ewidencja_czasu_pracy` (host `127.0.0.1`, port `55432`, użytkownik `projektowaniebazdanych`, hasło z `.env`). Na schemacie `work_time` zakładka **ER Diagram** rysuje diagram z prawdziwych kluczy obcych. Przed migracją widać na nim `Availability → Employee`, a po migracji (odśwież przez `F5`) `Availability → Contract` i `Availability → Annex`.

## Przebieg

| Czas | Co mówimy | Co pokazujemy |
|---|---|---|
| 1 min | Zamiast historii zespołów (zajęcia 7) łączymy dostępność z umową i aneksami. Dziś deklaracja nie wie, w ramach której umowy i których jej warunków jest składana. Nie da się więc sprawdzić, czy pracownik deklaruje tyle dostępności, ile wymaga jego etat. Nie mamy też definicji „przekroczenia czasu pracy” z F35. | Sekcja 0, przykład Anny: 1/2 etatu, norma 84 h, aneks od kwietnia, druga umowa zlecenia, tabela wymogu w tygodniu 30.03–5.04 |
| 1,5 min | Na diagramie Contract → Availability zastępuje Employee → Availability i dochodzi nowy związek Annex `0..1` → Availability. Umowa i aneks dostają limit nadgodzin. Nadal 21 encji i 24 relacje. | Otwórz `docs/Zajecia_8_diagram_ER.png` w VS Code, potem diagram relacji z dbdiagram.io. W DBeaverze **ER Diagram** pokazuje jeszcze stan przed migracją: `Availability → Employee` |
| 1,5 min | Normalizacja: gdyby zostawić `employee_id`, powstałaby zależność przechodnia id_dostepnosci → id_umowy → id_pracownika, czyli naruszenie 3NF. Aneks wskazujemy numerem w ramach umowy, złożonym kluczem obcym do (`contract_id`, `annex_number`), a nie przez `annex_id`, bo `annex_id → contract_id` dałoby kolejną zależność przechodnią. Numer aneksu wynika z dat, ale lewa strona tej ZF, (umowa, początek deklaracji), jest kluczem kandydującym, a zgodność pilnuje trigger. Normy i wymogu nie zapisujemy, bo są wyliczalne. | Sekcja 4.2 |
| 2 min | Migracja na naszych danych: każda deklaracja dostaje umowę obowiązującą w całym jej okresie, a potem aneks, którego warunki obejmują ten okres (1322 deklaracje). Umowy o pracę dostają limit 150 h. 230 deklaracji leży przed początkiem pierwszej umowy, czyli to błąd w danych z generatora, który nowe więzy wykryły. Zapisujemy je w Audit i usuwamy. | Kliknij **Zaj8: migracja – próba** i omów raport. Potem **Zaj8: migracja** → „tak”. W DBeaverze odśwież **ER Diagram** (`F5`): teraz jest `Availability → Contract` |
| 1,5 min | Więzy: FK z RESTRICT do umowy i złożony FK z RESTRICT do aneksu, 2 × CHECK na limit, EXCLUDE na nakładające się deklaracje, 4 odroczone triggery na reguły międzytabelowe. Okresy warunków opisuje widok `contract_terms`. Nadgodzin ani niespełnionego wymogu nie blokujemy w bazie, bo system ma ostrzegać, a nie odrzucać zapisy. | Tabela 5.6, potem **na żywo** kliknij **Zaj8: testy więzów**. Najpierw widać, z jakich umów i aneksów pochodzą warunki zmigrowanych deklaracji, potem deklaracje Anny i jej wymóg czasu pracy: jeden tydzień, dwa wiersze, bo od 1 kwietnia obowiązuje aneks. Na końcu 24 linie `OK` z kodem i powodem odrzucenia |
| 0,5 min | Raport nr 8 i generator już działają na nowym schemacie, a raport 8 przy okazji przestał ignorować aneksy. Nowy raport F38 pokazuje pokrycie wymiaru etatu deklaracjami w bieżącym miesiącu. Na zajęcia 9 zostaje raport nadgodzin i porównanie planów EXPLAIN. | Sekcja 6.3–6.4 |

Po zajęciach możecie zostawić bazę po migracji (raporty i generator są już do niej dostosowane) albo wrócić do stanu sprzed migracji przez **Zaj8: więcej → Przywróć najnowszą kopię**.

## Możliwe pytania

- **Czy dodatkowe złączenie z Contract nie spowolni zapytań?** Złączenie jest po kluczu głównym Contract, a indeks GiST z ograniczenia EXCLUDE zaczyna się od `contract_id`. Zmierzymy to na zajęciach 9, porównując plany EXPLAIN raportu nr 8 przed migracją i po niej.
- **Dlaczego EXCLUDE, a nie trigger?** Jest deklaratywne, oparte na indeksie i odporne na równoległe transakcje. UNIQUE nie wystarczy, bo porównuje równość, a nie nakładanie się przedziałów.
- **Dlaczego triggery są odroczone?** HR może w jednej transakcji zarejestrować aneks i przepiąć albo poprawić deklaracje z jego okresu. Pokazują to testy „new annex takes over July and the declaration is moved to it in the same transaction” i „new annex shortens the contract and the declaration is removed in the same transaction” w wyniku przycisku **Zaj8: testy więzów**.
- **Dlaczego numer aneksu, a nie `annex_id`?** `annex_id` wyznacza umowę, więc przy zostawionym `contract_id` byłaby to zależność przechodnia. `contract_id` musi zostać, bo deklaracja sprzed pierwszego aneksu nie ma aneksu. Para (`contract_id`, `annex_number`) jest kluczem kandydującym Annex, więc złożony klucz obcy nie tworzy redundancji i nie pozwala wskazać aneksu innej umowy.
- **Skoro aneks wynika z daty, po co go zapisywać?** Deklaracja ma jawnie mówić, z jakiego etatu liczy się jej wymóg czasu pracy. Bez tego dodanie aneksu po cichu zmieniałoby wymóg dla już złożonych deklaracji. Teraz baza wymaga jawnego przepięcia, a raport F38 łączy deklaracje z warunkami bez wyliczania aneksu z dat.
- **Dlaczego w raporcie F38 prawie nikt nie spełnia wymogu?** Generator zapisuje 0–3 jednodniowych deklaracji na pracownika, więc na tych danych dostępność nie pokrywa etatu. Wynik spełniony i niespełniony pokazują dane testowe Anny w **Zaj8: testy więzów**.
- **Po co `FOR UPDATE` w triggerze sprzecznych deklaracji?** Bez blokady dwie równoległe transakcje mogłyby wstawić dwie strony sprzeczności, bo żadna nie widzi niezatwierdzonego wiersza drugiej.
- **Dlaczego triggery nie sprawdziły starych danych?** Triggery działają tylko przy zmianach. Dlatego migracja na końcu sprawdza wszystkie zmigrowane wiersze tymi samymi regułami (sekcja 5 raportu migracji, same zera).
- **Dlaczego usunęliście 230 deklaracji, a nie przypisaliście ich do późniejszej umowy?** Deklaracja sprzed zatrudnienia narusza regułę F24 i nie ma umowy, do której mogłaby należeć. Nic nie ginie bez śladu: każdy wiersz jest w Audit jako JSON z powodem usunięcia, a cała baza jest w kopii z `backups/`.
- **Skąd 416 h?** Art. 131 KP pozwala przeciętnie na 48 h tygodniowo łącznie z nadgodzinami, czyli 8 h × 52 tygodnie. Domyślny limit z art. 151 § 3 KP to 150 h.
- **Czy każda godzina ponad wymiar to nadgodzina?** Nie, np. przy niepełnym etacie. System pokazuje przekroczenie wymiaru z umowy, a kwalifikację prawną i rozliczenie zostawiamy kadrom (poza zakresem).

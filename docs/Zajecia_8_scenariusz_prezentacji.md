# Zajęcia 8: scenariusz prezentacji (ok. 7 minut)

Materiał: [Zajecia_8_Modyfikacja_faza_logiczna.md](Zajecia_8_Modyfikacja_faza_logiczna.md). Do pokazania na ekranie: diagram [Zajecia_8_diagram_ER.png](Zajecia_8_diagram_ER.png), diagram relacji z dbdiagram.io i terminal albo DBeaver z bazą demo.

## Przygotowanie (raz, przed zajęciami)

Baza demo jest osobną bazą w tym samym kontenerze, więc dane z generatora w `ewidencja_czasu_pracy` zostają nietknięte.

```bash
docker compose up -d --wait
docker compose exec -T postgres createdb -U projektowaniebazdanych ewidencja_zaj8_demo
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U projektowaniebazdanych -d ewidencja_zaj8_demo < sql/01_schema.sql
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U projektowaniebazdanych -d ewidencja_zaj8_demo < sql/06_modification_schema.sql
```

Sprawdzenie, czy demo działa (wynik ma się kończyć 18 liniami `NOTICE:  OK: …`):

```bash
docker compose exec -T postgres psql -X -U projektowaniebazdanych -d ewidencja_zaj8_demo < sql/07_modification_tests.sql
```

Skrypt `07` kończy się `ROLLBACK`, więc można go uruchamiać dowolnie wiele razy.

**Diagram relacji:** wklej [diagrams/relational_after.dbml](diagrams/relational_after.dbml) do dbdiagram.io, ułóż tabele i wyeksportuj PNG. Zmienione tabele mają pomarańczowy nagłówek.

**DBeaver:** dodaj połączenie do `ewidencja_zaj8_demo` (host `127.0.0.1`, port `55432`, użytkownik `projektowaniebazdanych`). Następnie otwórz schemat `work_time` i przejdź do zakładki **ER Diagram**. Ten diagram DBeaver rysuje z prawdziwych kluczy obcych bazy, więc widać na nim `Availability.contract_id → Contract`.

## Przebieg

| Czas | Co mówimy | Co pokazujemy |
|---|---|---|
| 1 min | Zamiast historii zespołów (zajęcia 7) łączymy dostępność z umową i aneksami. Dziś deklaracja nie wie, w ramach której umowy jest składana. Nie mamy też definicji „przekroczenia czasu pracy” z F35. | Sekcja 0, przykład Anny: 1/2 etatu, norma 84 h, aneks od kwietnia, druga umowa zlecenia |
| 1,5 min | Na diagramie zmienia się jeden związek: Contract → Availability zamiast Employee → Availability. Umowa i aneks dostają limit nadgodzin. Nadal 21 encji i 24 relacje. | `Zajecia_8_diagram_ER.png`, potem diagram relacji z dbdiagram.io albo DBeaver |
| 1,5 min | Normalizacja: gdyby zostawić `employee_id`, powstałaby zależność przechodnia id_dostepnosci → id_umowy → id_pracownika, czyli naruszenie 3NF. Aneksu nie wskazujemy, bo wynika z umowy i daty. Normy nie zapisujemy, bo jest wyliczalna. | Sekcja 4.2 |
| 2 min | Więzy: FK z RESTRICT, 2 × CHECK na limit, EXCLUDE na nakładające się deklaracje, 4 odroczone triggery na reguły międzytabelowe. Nadgodzin nie blokujemy w bazie, bo system ma ostrzegać, a nie odrzucać zapisy. | Tabela 5.6, potem **na żywo** `sql/07_modification_tests.sql`: tabela „terms_from” (warunki z umowy lub z aneksu 1) i linie `OK` |
| 0,5 min | Na zajęciach 9: migracja istniejących deklaracji do umów, poprawa raportu nr 8 (przy okazji znaleźliśmy w nim błąd: ignoruje aneksy) i nowy raport nadgodzin. | Sekcja 6 |

## Możliwe pytania

- **Czy dodatkowe złączenie z Contract nie spowolni zapytań?** Złączenie jest po kluczu głównym Contract, a indeks GiST z ograniczenia EXCLUDE zaczyna się od `contract_id`. Zmierzymy to na zajęciach 9, porównując plany EXPLAIN raportu nr 8 przed zmianą i po niej.
- **Dlaczego EXCLUDE, a nie trigger?** Jest deklaratywne, oparte na indeksie i odporne na równoległe transakcje. UNIQUE nie wystarczy, bo porównuje równość, a nie nakładanie się przedziałów.
- **Dlaczego triggery są odroczone?** HR może w jednej transakcji skrócić umowę aneksem i poprawić deklaracje. Pokazuje to test „annex shortens the contract and the declaration is removed in the same transaction”.
- **Po co `FOR UPDATE` w triggerze sprzecznych deklaracji?** Bez blokady dwie równoległe transakcje mogłyby wstawić dwie strony sprzeczności, bo żadna nie widzi niezatwierdzonego wiersza drugiej.
- **Skąd 416 h?** Art. 131 KP pozwala przeciętnie na 48 h tygodniowo łącznie z nadgodzinami, czyli 8 h × 52 tygodnie. Domyślny limit z art. 151 § 3 KP to 150 h.
- **Czy każda godzina ponad wymiar to nadgodzina?** Nie, np. przy niepełnym etacie. System pokazuje przekroczenie wymiaru z umowy, a kwalifikację prawną i rozliczenie zostawiamy kadrom (poza zakresem).
- **Co z danymi, które już są w bazie?** Skrypt `06` działa tylko na pustym schemacie i sam to sprawdza. Migracja istniejących deklaracji to zadanie zajęć 9.

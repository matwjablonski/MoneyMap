# Podatki w kontekstach: rodzaje, częstotliwości, terminy, płatności

Data: 2026-12-18 · Status: projekt do akceptacji

## Po co

Użytkownik prowadzi JDG i spółkę z o.o. (oraz finanse prywatne). Kwoty podatków i składek podaje księgowość; dziś historia płatności jest w osobnych arkuszach (po jednym na firmę: okres, kwota, status, termin płatności, data płatności dla CIT / PIT / VAT / ZUS). Chce mieć to w Money Map: dla każdej firmy wskazać, jakie podatki płaci i jak często, widzieć terminy zgodne z polskimi przepisami, zapisywać kwoty i zapłaty oraz widzieć te płatności w Wydatkach, tak jak dziś widzi raty zobowiązań i składki polis.

Money Map nadal **nie wylicza** podatków (zgodnie z kierunkiem z `2026-12-16-finance-contexts-design.md`): kwoty wpisuje użytkownik albo przychodzą z importu arkusza.

## Cele

1. W każdym kontekście (prywatny, JDG, spółka) użytkownik ustawia listę podatków, które płaci. Każdy podatek ma własną częstotliwość (np. VAT miesięcznie albo kwartalnie) i własną regułę terminu.
2. Domyślne reguły terminów odpowiadają przepisom (tabela niżej), z przesunięciem terminu przypadającego w sobotę, niedzielę lub dzień ustawowo wolny na następny dzień roboczy. Regułę można zmienić w ustawieniach podatku.
3. Nowa sekcja paska bocznego **Podatki**: lista płatności (okres, rodzaj, kwota, termin, status, data zapłaty) z najbliższymi terminami na górze; dodawanie / edycja kwoty, statusu, daty zapłaty i — wyjątkowo — terminu pojedynczej płatności.
4. Płatności podatków pojawiają się w **Wydatkach** w miesiącu terminu, jako pozycje planowane (jak raty zobowiązań i składki polis), w kategorii „Podatki”. Oznaczenie jako opłacone w Wydatkach oznacza płatność jako zapłaconą w Podatkach i odwrotnie.
5. Import historii z arkusza CSV w formacie użytkownika (oba warianty dat), z podglądem i oznaczeniem podejrzanych dat przed zapisem.

## Nie-cele

- Wyliczanie kwot podatków, deklaracje, integracja z e-Urzędem / PUE ZUS.
- Powiadomienia systemowe o terminach (może być kolejnym krokiem; sekcja Podatki pokazuje najbliższe terminy).
- Ujęcie niezapłaconych podatków w Wartości netto / zobowiązaniach.
- Pełny kalendarz wyjątków (np. przedłużenia terminów ustawą, jak w 2020 r.): obsługuje je ręczna zmiana terminu płatności.
- Zwroty podatku (nadpłaty) jako przychód.
- Wykrywanie lub ukrywanie ręcznych wpisów podatków już istniejących w Wydatkach. Decyzja użytkownika: porządkuje je sam; do tego czasu sumy miesięcy mogą liczyć tę samą płatność dwa razy.

## Anty-cele

- Utrata lub zmiana istniejących danych; zapis w nowym formacie bez kopii zapasowej poprzedniego pliku.
- Podatki jednego kontekstu widoczne lub zapisane w innym.
- Ciche „poprawianie” danych z importu: każda zmiana względem pliku jest pokazana i zatwierdzona przez użytkownika.
- Prawdziwe dane podatkowe w repozytorium (repo publiczne: testy na danych syntetycznych).

## Ograniczenia

- macOS 14+, SwiftUI, Swift Package; jeden `budget.json` z kontekstami (format 4 dziś), zapis lokalny lub koordynowany w iCloud Drive.
- Kwoty w groszach (`Int`), daty jako tekst `yyyy-MM-dd`, miesiące `yyyy-MM`, identyfikatory `String` (konwencje projektu).
- Planowane wydatki są dziś wyprowadzane z innych danych: `HouseholdLiability.expenseEntries(in:)` (id `planned-liability:…`) i `InsurancePolicy.premiumEntry(in:)` (id `planned-insurance:…`), z obsługą oznaczania opłacenia w `BudgetView`. Podatki idą tą samą drogą.
- Wydatki pokazują tylko miesiące istniejące w `document.months`.

## Podejścia

| | Opis | Zalety | Wady |
|---|---|---|---|
| **A (wybrane)** | Osobny model podatków w dokumencie kontekstu: ustawienia podatków + płatności za okresy; wpisy Wydatków wyprowadzane jak przy polisach | Pasuje do opisu (częstotliwość per podatek, reguły terminów, statusy, okresy); spójne z istniejącym wzorcem planowanych wydatków | Najwięcej nowego kodu; podnosi format pliku do 5 |
| B | Podatek jako rodzaj Zobowiązania (raty z terminami, powtarzanie) | Szybki start | Brak okresów, statusu „Umorzono” i reguł terminów; saldo do spłaty bez sensu dla podatków |
| C | Podatki jako zwykłe wydatki z dodatkowymi polami | Najmniej kodu | Brak miejsca na ustawienia podatku firmy i częstotliwość |

Użytkownik wybrał **A**.

## Projekt

### Model danych (w `BudgetDocument` kontekstu)

`taxes: [TaxObligation]?` — ustawienia podatków kontekstu:

- `id`, `kind` (`TaxKind`: `pitAdvance`, `pitAnnual`, `pitPayer`, `citAdvance`, `citAnnual`, `vat`, `zus`, `propertyTax`, `other`), `name` (domyślnie z rodzaju; wymagane dla `other`),
- `frequency` (`monthly`, `quarterly`, `annual`, `installments`),
- `dueRule`: dzień terminu (1–31 lub „ostatni dzień miesiąca”) i liczba miesięcy po końcu okresu (dla `installments`: lista dat w roku `MM-dd`), `shiftsToBusinessDay` (domyślnie tak),
- `startPeriod` (pierwszy okres), opcjonalnie `endPeriod` (podatek przestał obowiązywać; zastępuje osobną flagę aktywności).

`taxPayments: [TaxPayment]?` — płatności:

- `id`, `taxID`, `periodStart` i `periodEnd` (`yyyy-MM`; miesiąc: oba równe; kwartał: pierwszy i ostatni miesiąc; rok: `yyyy-01`…`yyyy-12`; rata: jej miesiąc), `amountCents` (0 = „nie dotyczy”), `dueDate` (zapisany przy tworzeniu z reguły; edytowalny), `status` (`due`, `paid`, `remitted` — „Do zapłaty”, „Zapłacono”, „Umorzono”), `paidDate` (opcjonalna).

Termin jest zapisywany w płatności, nie liczony przy każdym odczycie: zmiana reguły dotyczy płatności tworzonych później, a historia (np. ZUS spółki przed 2022 r., VAT z terminem przedłużonym) zostaje taka, jak była.

**Zmiana częstotliwości** (np. VAT miesięczny w pierwszym roku, potem kwartalny) *(decyzja projektanta)*: każda płatność pamięta własny okres (`periodStart`…`periodEnd`), więc zmiana `frequency` podatku działa tylko na okresy tworzone później i nie zmienia znaczenia historii. „Do uzupełnienia” obejmuje okresy bieżącej częstotliwości bez płatności; okres częściowo pokryty dawnymi płatnościami jest proponowany jako jego niepokryte miesiące. Import przyjmuje okres każdej płatności z danych (kwota co 3 miesiące → kwartał kończący się w tym miesiącu), także gdy w jednej kolumnie częstotliwość się zmienia.

Walidacja przy dekodowaniu: unikalne id, `taxID` wskazuje istniejący podatek, okresy płatności jednego podatku nie nakładają się, `periodStart <= periodEnd`, poprawne daty, `amountCents >= 0`.

### Domyślne rodzaje i reguły (podawane przy dodawaniu podatku; wszystko można zmienić)

| Rodzaj | Gdzie proponowany | Częstotliwość domyślna (do wyboru) | Termin |
|---|---|---|---|
| Zaliczka PIT | JDG | miesięcznie (kwartalnie) | 20. dzień miesiąca po okresie |
| PIT (płatnik, zaliczki pracowników) | spółka, JDG | miesięcznie | 20. dzień miesiąca po okresie |
| PIT roczny | prywatny, JDG | rocznie | 30 kwietnia roku następnego |
| Zaliczka CIT | spółka | miesięcznie (kwartalnie) | 20. dzień miesiąca po okresie |
| CIT roczny | spółka | rocznie | ostatni dzień 3. miesiąca po roku |
| VAT | JDG, spółka | miesięcznie (kwartalnie) | 25. dzień miesiąca po okresie |
| ZUS | JDG: 20. dzień; spółka: 15. dzień | miesięcznie | dzień miesiąca po okresie (art. 47 ustawy o sus) |
| Podatek od nieruchomości | prywatny, JDG: raty 15.03, 15.05, 15.09, 15.11; spółka: miesięcznie do 15. | raty / miesięcznie | wg rodzaju |
| Inny | wszędzie | dowolna | dowolny |

Przesunięcie: termin w sobotę, niedzielę lub dzień ustawowo wolny → następny dzień roboczy (art. 12 § 5 Ordynacji podatkowej; ZUS analogicznie). Kalendarz świąt liczony w kodzie (stałe święta, Wielkanoc i święta ruchome, Wigilia od 2025 r.).

### Sekcja „Podatki”

- Nowa pozycja `Section.taxes` w pasku bocznym, we wszystkich kontekstach.
- Góra: najbliższe niezapłacone terminy (np. do końca następnego miesiąca) z sumą; terminy po czasie wyróżnione.
- Lista płatności pogrupowana wg okresu (najnowsze u góry, lata zwijane), kolumny: okres, podatek, kwota, termin, status, data zapłaty; filtr wg podatku i statusu.
- Okresy bez wpisanej kwoty (od pierwszego okresu podatku, także luki w historii i niepokryta część okresu po zmianie częstotliwości), których termin już minął lub przypada do końca następnego miesiąca, pokazywane jako „do uzupełnienia” (nie są zapisywane, dopóki użytkownik nie wpisze kwoty).
- Edycja płatności w arkuszu: kwota, status, data zapłaty, termin (z przyciskiem „przywróć z reguły”).
- Pusta sekcja: zachęta „Ustaw podatki” + „Importuj z arkusza”.

### Ustawienia podatków kontekstu

Arkusz „Ustaw podatki” otwierany z sekcji Podatki oraz przyciskiem „Podatki” w wierszu kontekstu w **Ustawienia → Konteksty** (jak „Udziały”). Lista podatków z możliwością dodania (z listy rodzajów właściwych dla rodzaju kontekstu + „Inny”), zmiany częstotliwości, reguły terminu, okresu początkowego/końcowego oraz usunięcia. Usunięcie podatku z płatnościami wymaga potwierdzenia i usuwa jego płatności (z odpowiadającymi wpisami w Wydatkach); alternatywą jest ustawienie okresu końcowego.

### Wydatki

- `BudgetDocument.scheduledTaxEntries(in month:)` zwraca `BudgetEntry` dla płatności z `dueDate` w danym miesiącu, `amountCents > 0` i statusem innym niż „Umorzono”; id `planned-tax:<paymentID>`, kategoria „Podatki”, nazwa „<podatek> · <okres>”, nowe pole `plannedTaxPaymentID`.
- Oznaczenie opłacenia w Wydatkach ustawia status „Zapłacono” i datę zapłaty = dzisiaj (jeśli pusta); odznaczenie przywraca „Do zapłaty” i czyści datę zapłaty. Wpisy nie są edytowalne w Wydatkach; ikona otwiera płatność w sekcji Podatki (jak przy polisach i zobowiązaniach).

### Import z arkusza CSV

- Przycisk „Importuj z arkusza” w sekcji Podatki aktywnego kontekstu; wybór pliku `.csv` (separator `;`).
- Rozpoznanie: wiersz 1 — nazwy podatków nad grupami 4 kolumn (Kwota, Status, Termin płatności, Data płatności); wiersz 2 — nagłówki; dalej okresy `MM.yyyy`; wiersz sum na końcu ignorowany. Kwoty `1.234,56 PLN`; daty `dd.MM.yyyy` lub `yyyy-MM-dd`; „nie dotyczy”, „-”, puste pola → brak wartości; statusy „Zapłacono”, „Umorzono”, (inne → „Do zapłaty”).
- Mapowanie kolumn na podatki kontekstu po nazwie (CIT → zaliczka CIT, PIT → zaliczka PIT w JDG / PIT płatnik w spółce, VAT, ZUS); brakujący podatek jest proponowany do utworzenia z częstotliwością odgadniętą z danych (np. VAT z kwotami tylko co 3 miesiące → kwartalnie) — do zmiany w podglądzie.
- Wiersze bez kwoty pomijane; kwota 0 zapisywana jako „nie dotyczy” tylko gdy w pliku jest termin.
- Podgląd: liczba płatności na podatek, konflikty z istniejącymi płatnościami (domyślnie: nie nadpisuj), oraz **podejrzane daty** z proponowaną poprawką roku — termin dalej niż 183 dni od terminu z reguły, data zapłaty przed początkiem okresu albo wcześniej niż tydzień przed jego końcem. Zapłaty dużo po terminie nie są oznaczane: takie spóźnione wpłaty się zdarzają. Poprawki są zaznaczone domyślnie, można je odznaczyć lub zmienić.
- Import nie tworzy miesięcy w Wydatkach; historyczne płatności widać w Wydatkach tylko w istniejących miesiącach.

### Format pliku

Pierwszy zapis podatków podnosi `formatVersion` do 5 (jak przy udziałach i wycenie spółki), po zapisaniu kopii poprzedniego pliku istniejącym mechanizmem. Dekodowanie odrzuca `taxes` / `taxPayments` w pliku o formacie < 5.

## Weryfikacja

- Testy jednostkowe (dane syntetyczne): reguły terminów dla każdego rodzaju i częstotliwości, przesunięcia (weekendy, święta ruchome, Wigilia, przełom roku), pojedynczy kwartał / rok / raty; walidacja dekodowania i format 5 z kopią; wyprowadzanie wpisów Wydatków i synchronizacja opłacenia w obie strony; izolacja kontekstów.
- Parser CSV na syntetycznych plikach w obu formatach dat, z wierszem sum, „nie dotyczy”, „-”, pustymi okresami, statusem „Umorzono” i podejrzanymi datami.
- Ręczny import obu prawdziwych arkuszy użytkownika (poza repo) na kopii danych; porównanie sum na podatek z wierszem sum arkusza.
- Sprawdzenie w działającej aplikacji: sekcja Podatki, ustawienia, Wydatki, przełączanie kontekstów.

## Do decyzji wykonawcy

- Dokładny układ widoków i komponentów (w stylu istniejących sekcji).
- Wewnętrzny podział plików (`Tax.swift`, `TaxCalendar.swift`, `TaxImport.swift`, `TaxViews.swift`).
- Próg „najbliższych terminów” i dokładne heurystyki podejrzanych dat (w granicach opisanych wyżej).

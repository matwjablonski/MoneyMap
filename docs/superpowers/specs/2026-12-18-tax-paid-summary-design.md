# Podsumowanie zapłaconych podatków

**Cel:** w sekcji Podatki widać, ile zapłacono każdego podatku w danym roku, oraz wykres lat.

**Decyzje użytkownika:** liczą się tylko płatności „Zapłacono” z kwotą > 0; płatność należy do roku końca okresu (ZUS za 12.2025 zapłacony w styczniu 2026 r. liczy się do 2025 r.), zgodnie z rozliczeniem i wierszem sum w arkuszach.

**Podejście:** jedna karta „Zapłacone podatki” między „Najbliższymi terminami” a filtrami. Rozważane: osobny wykres na każdy podatek (za dużo miejsca), linie (gorzej pokazują sumę roku). Wybrane: słupek na rok, podzielony na podatki (Swift Charts, jak w Wydatkach).

**Projekt:**
- `BudgetDocument.paidTaxSummaries() -> [TaxYearSummary]`: lata rosnąco; w roku sumy i liczba płatności na podatek w kolejności podatków z ustawień; podatki bez zapłat pominięte.
- Karta: wybór roku (domyślnie ostatni), suma roku, lista podatków z kwotą i liczbą płatności (to też tabelaryczna wersja wykresu). Wykres: słupki skumulowane na rok, kolor stały dla podatku (kolejność z ustawień, paleta kategoryczna, osobne odcienie dla ciemnego trybu), legenda, kliknięcie słupka wybiera rok, wybrany rok wyróżniony.
- Ponad 8 podatków: dalsze łączone w „Inne”.
- Filtry listy nie zmieniają podsumowania.

**Poza zakresem:** podział na rok zapłaty, eksport, porównania procentowe.

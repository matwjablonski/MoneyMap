# Raport kasowy spółki — projekt

## Cel i powód

Spółka z o.o. prowadzi kasę gotówkową. Co miesiąc księgowa dostaje raport kasowy: numer „MM/rrrr”, okres, dane spółki, stan „z przeniesienia”, operacje gotówkowe (data dokumentu, nr dokumentu, kontrahent, opis, rodzaj kosztu, przychód / rozchód), stan kasy po każdej operacji i podsumowanie (razem obroty, stan poprzedni, stan obecny, razem). Dziś użytkownik prowadzi go w arkuszu. Money Map ma go prowadzić i na żądanie zapisywać jako PDF dla księgowej, a stan kasy ma się liczyć do gotówki spółki.

## Decyzje użytkownika

- Raport tylko dla kontekstu „Spółka z o.o.”; w JDG i prywatnym go nie ma.
- Raport obejmuje wyłącznie płatności gotówkowe.
- Raport jest osobny od Wydatków: jego operacje nie tworzą wpisów w Wydatkach ani w Przychodach.
- Stan kasy jest powiązany z gotówką spółki w wariancie „pozycja tylko do odczytu”: w Gotówce spółki widać pozycję „Kasa (raport kasowy)” ze stanem z raportów, liczoną do wartości netto; zmienia się ją wyłącznie w raporcie.
- PDF na żądanie, dla księgowej.
- Raporty z minionych miesięcy można swobodnie edytować (bez zamykania). Przy zmianie raportu, po którym są późniejsze raporty, aplikacja ostrzega, że zmienią się ich stany, i wymienia ich numery.
- Spółka nie ma kasy wpisanej ręcznie w Gotówce, więc nie ma podwójnego liczenia do usunięcia ani migracji istniejącej pozycji.

## Cele

1. Raporty miesięczne w kontekście spółki: tworzenie raportu za miesiąc, dodawanie, edycja i usuwanie operacji, podgląd wyliczonych stanów.
2. Stan „z przeniesienia” = stan obecny poprzedniego raportu; dla pierwszego raportu stan początkowy wpisany ręcznie.
3. Dane spółki do nagłówka (pełna nazwa, adres, NIP) w ustawieniach kontekstu spółki.
4. Eksport PDF raportu wybranego miesiąca w układzie arkusza użytkownika, zapis w miejscu wybranym przez użytkownika.
5. Pozycja „Kasa (raport kasowy)” w Gotówce spółki i w aktywach (Przegląd/wartość netto spółki oraz bilans rodziny, gdzie liczy się gotówka kontekstu).

## Poza zakresem

- Powiązanie z Wydatkami, Przychodami, podatkami.
- Waluty inne niż PLN (kasa w PLN).
- KP/KW (dowody wpłaty/wypłaty), numeracja dokumentów, podpisy.
- Import historii z arkusza.

## Anty-cele

- Utrata danych lub zmiana formatu pliku bez kopii (`budget-before-cash-report.json`, jak przy poprzednich zmianach formatu).
- Rozjazd stanów: stan „z przeniesienia” i pozycja w Gotówce zawsze wyliczane, nigdy przepisywane ręcznie (poza stanem początkowym pierwszego raportu).
- Raport widoczny lub liczony w innym kontekście niż spółka.
- Prawdziwe dane spółki w repozytorium (testy na danych syntetycznych).

## Podejścia rozważone

- Powiązanie z gotówką: (1) pozycja wyliczana tylko do odczytu — **wybrane**; (2) raport dopisuje wpłaty/wypłaty do istniejącej pozycji gotówki — odrzucone, zmiana w Gotówce nie wraca do raportu; (3) ręczne „ustaw stan z raportu” — odrzucone, łatwo zapomnieć.
- PDF: (a) widok SwiftUI renderowany do PDF (`ImageRenderer` + kontekst PDF), strona po stronie — **wybrane**, bez zależności, ten sam język co reszta UI; (b) rysowanie Core Graphics/NSAttributedString — więcej kodu układu; (c) HTML + WebKit — dodatkowa warstwa i asynchroniczność.

## Model

- `CashReport { month: "yyyy-MM", openingBalanceCents: Int?, entries: [CashReportEntry] }` przechowywany w `BudgetDocument.cashReports: [CashReport]?` (tylko w kontekście spółki). `openingBalanceCents` ustawiane tylko w najwcześniejszym raporcie; w kolejnych `nil` (stan przenoszony).
- `CashReportEntry { id, date: "yyyy-MM-dd" (w miesiącu raportu), documentNumber, counterparty, description, costType, incomeCents, expenseCents }`; dokładnie jedno z `incomeCents`/`expenseCents` > 0. Kolejność wierszy: data, potem kolejność dodania (Lp nadawane przy wyświetlaniu).
- Wyliczane: stan z przeniesienia, stan po każdym wierszu, razem przychody/rozchody, stan obecny, „Razem” (stan poprzedni + przychody = rozchody + stan obecny, jak w arkuszu).
- Raporty tworzą ciąg miesięcy bez dziur: nowy raport to następny miesiąc po ostatnim albo (pierwszy) dowolny miesiąc. Usunąć można tylko ostatni raport; najwcześniejszy pozostaje nośnikiem stanu początkowego.
- Stan kasy może spaść poniżej zera tylko z ostrzeżeniem w UI (w arkuszu bywa „(30,00)”), zapis jest dozwolony.
- `FinanceContext` dostaje dane spółki: `companyDetails { legalName, address, taxID (NIP) }?` — tylko dla spółki.
- Format pliku 6 (`cashReportFormatVersion`); plik z raportami lub danymi spółki wymaga ≥ 6; pierwszy zapis podnosi format z kopią `budget-before-cash-report.json`.

## Gotówka i aktywa

- `BudgetDocument.cashRegisterBalance(asOf: "yyyy-MM-dd") -> Int?`: stan kasy po operacjach do daty włącznie (od stanu początkowego pierwszego raportu); `nil`, gdy brak raportów lub data przed pierwszym raportem.
- Zakładka Gotówka w spółce: wiersz „Kasa (raport kasowy)”, PLN, bez edycji, z przyciskiem przejścia do raportu.
- Przegląd/wartość netto: kwota dodawana do aktywa „Gotówka”; bilans rodziny: osobny wiersz „PLN · Kasa (raport kasowy)” — tam, gdzie dziś liczą się `allCashPositions`. Ujemny stan nie zmniejsza aktywów (liczony jako 0) — decyzja projektanta.

## Widoki

- Sekcja „Raport kasowy” w pasku bocznym, tylko gdy aktywny kontekst to spółka z o.o.
- Wybór miesiąca raportu (lista istniejących raportów) i przycisk „Nowy raport” (następny miesiąc; dla pierwszego — wybór miesiąca i stan początkowy).
- Nagłówek z numerem, okresem, danymi spółki (lub wezwaniem do uzupełnienia w ustawieniach), tabela operacji z Lp i stanem kasy, wiersz „z przeniesienia”, podsumowanie jak w arkuszu.
- Edytor operacji: data (ograniczona do miesiąca), nr dokumentu, kontrahent, opis, rodzaj kosztu (tekst z podpowiedziami z wcześniej użytych), przychód albo rozchód (przełącznik + kwota).
- „Zapisz PDF…”: okno zapisu, domyślna nazwa `Raport kasowy MM-rrrr.pdf`.
- Ustawienia → Konteksty, wiersz spółki: „Dane spółki” (nazwa, adres, NIP).

## PDF

- A4 poziomo, tytuł „Raport kasowy”, nagłówek: „Raport kasowy nr MM/rrrr”, „za okres 01.MM.rrrr – ostatni dzień”, po prawej nazwa, adres, NIP.
- Kolumny: Lp, Data dokumentu, Nr dokumentu, Kontrahent, Opis, Rodzaj kosztu, Przychód, Rozchód, Stan kasy. Wiersz „z przeniesienia”. Tylko faktyczne wiersze (bez pustych do 20). Stan ujemny w nawiasach, kwoty „1.234,56 PLN” w stylu arkusza (format polski z separatorem tysięcy).
- Podsumowanie: Razem obroty (przychód, rozchód), Stan kasy poprzedni, Stan kasy obecny, Razem.
- Przy wielu wierszach tabela na kolejnych stronach z powtórzonym nagłówkiem kolumn; podsumowanie na ostatniej stronie; numer strony.

## Weryfikacja

- Testy jednostkowe: wyliczenia stanów i sum (w tym przykład z arkusza: 12 345,67 − 30,00 = 12 315,67), przenoszenie między miesiącami, walidacja (data poza miesiącem, oba lub żadne z przychód/rozchód, dziura w miesiącach), format 6 i odrzucenie w starszym formacie, `cashRegisterBalance(asOf:)`, brak raportu w kontekście innym niż spółka.
- PDF: test, że generowanie daje poprawny plik PDF z oczekiwaną liczbą stron i tekstem (PDFKit), plus ogląd na ekranie w odizolowanej kopii aplikacji.

## Decyzje projektanta (do sprawdzenia przez użytkownika)

- Tylko PLN; tylko faktyczne wiersze w PDF (bez pustych do 20).
- Stan ujemny dozwolony z ostrzeżeniem; w aktywach liczony jako 0.
- Usunąć można tylko ostatni raport; nowy raport to zawsze następny miesiąc.
- Ostrzeżenie o zmianie późniejszych raportów pojawia się przy zapisie operacji i zmianie stanu początkowego, jeśli istnieją późniejsze raporty.

## Pozostawione budowniczemu

- Dokładny wygląd tabeli w aplikacji i szerokości kolumn PDF.
- Podział na strony (liczba wierszy na stronę).

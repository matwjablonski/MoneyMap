# Konteksty majątku: prywatny, JDG, spółka z o.o. (krok 1: wydzielenie)

Data: 2026-12-16 · Status: projekt do akceptacji (po przeglądzie wykonawcy)

## Po co

Money Map prowadzi dziś jeden, domowy zakres danych. Użytkownik zarządza trzema obszarami majątku:

- majątkiem prywatnym / rodzinnym,
- jednoosobową działalnością gospodarczą (JDG): prawnie majątek właściciela, ale prowadzony i rozliczany osobno,
- spółką z o.o., w której ma udziały i którą zarządza: jej majątek nie jest majątkiem prywatnym, dopóki nie zostanie jawnie przeniesiony (np. wykup auta), ale wartość udziałów i odpowiedzialność za jej zobowiązania (art. 299 KSH) dotyczą go pośrednio.

Aplikacja ma jednego użytkownika; nikt inny nie ma do niej dostępu.

## Docelowy kierunek (poza tym krokiem, dla kontekstu)

Kolejne kroki, nie objęte tym projektem:

- raport kasowy w kontekstach firmowych (ręczne wpłaty/wypłaty z datą, numerem dokumentu i saldem; eksport za okres dla księgowej),
- zestawienie majątku z wyceną i zobowiązań długoterminowych (leasingi) z eksportem,
- jawne przeniesienie składnika między kontekstami (z datą i kwotą, z zachowaniem historii),
- widok łączny: majątek prywatny + JDG + udziały w spółce (wycena ręczna), osobno ekspozycja na zobowiązania spółki; majątek spółki nie jest doliczany.

Poza zakresem całego kierunku: sprzedaż, zakupy, wyliczanie podatków, import wyciągów — robi to program księgowy.

## Cel tego kroku

Wydzielić konteksty tak, by każdy miał własny, niezależny komplet danych, a użytkownik przełączał się między nimi. Krok ma przygotować grunt pod powyższe funkcje, nie dostarcza żadnej z nich.

### Cele

1. Plik danych zawiera listę kontekstów; każdy kontekst ma pełny, niezależny `BudgetDocument` (budżet, przychody, aktywa, zobowiązania, polisy, inwestycje, rodzina itd.).
2. Istniejące dane po migracji stają się kontekstem „Prywatny / rodzinny” bez żadnej zmiany treści.
3. Użytkownik może dodać kontekst JDG lub spółki (nazwa + rodzaj), zmienić jego nazwę i go usunąć.
4. Przełącznik kontekstu na górze paska bocznego; nazwa aktywnego kontekstu jest zawsze widoczna.
5. Wszystkie istniejące widoki (przegląd, wartość netto, wydatki, …) pokazują i zmieniają wyłącznie dane aktywnego kontekstu.

### Nie-cele

- Raport kasowy, leasingi, przeniesienia, widok łączny, udziały, eksporty (kolejne kroki).
- Dopasowanie zestawu sekcji do rodzaju kontekstu (np. ukrycie „Mapy ochrony” w spółce). W tym kroku każdy kontekst ma te same sekcje.
- Współdzielenie danych rynkowych (katalog spółek giełdowych, kursy walut, historia WIG) między kontekstami.
- Dostęp dla innych osób, osobne pliki na kontekst.

### Anty-cele (porażka, nawet jeśli „działa”)

- Utrata lub zmiana jakichkolwiek istniejących danych przy migracji.
- Dane jednego kontekstu widoczne, liczone lub zapisane w innym — w szczególności wynik operacji rozpoczętej w kontekście X (pobranie ceny złota, kursów, dywidend, sprawdzenie obserwowanych cen, zapis) trafiający do kontekstu Y.
- Ciche nadpisanie pliku w formacie nieczytelnym dla starszej wersji bez kopii zapasowej.

## Ograniczenia

- macOS 14+, SwiftUI, Swift Package; dane w jednym `budget.json` lokalnie lub w wybranym folderze iCloud Drive (koordynowany zapis, wykrywanie konfliktów, blokada edycji przy niedostępnym pliku — zachowanie bez zmian).
- Około 117 miejsc w widokach czyta `store.document`; zapis i ładowanie w `BudgetStore` są złożone (migracje, importy z katalogu danych prywatnych, kopie zapasowe, zapis zdalny w tle).
- Pliki kwot w groszach (`Int`), identyfikatory jako `String`; zgodnie z istniejącymi konwencjami.
- Repozytorium jest publiczne: testy tylko na syntetycznych danych.

## Podejścia

| | Opis | Zalety | Wady |
|---|---|---|---|
| **A. Jeden plik, wiele kontekstów (wybrane)** | `budget.json` zawiera listę kontekstów, każdy z własnym `BudgetDocument`; sklep wystawia widokom dokument aktywnego kontekstu | Widoki niemal bez zmian; przeniesienia i widok łączny w przyszłości to jedna atomowa zmiana jednego pliku; obecny mechanizm zapisu/iCloud bez przebudowy | Nie da się udostępnić samej spółki (niepotrzebne: jeden użytkownik) |
| B. Plik na kontekst | `prywatny.json`, `jdg.json`, `spolka.json` w jednym folderze | Możliwość udostępnienia pliku spółki | Przeniesienia = zapis do dwóch plików, ryzyko rozjazdu przy synchronizacji iCloud; przebudowa przechowywania |
| C. Znacznik kontekstu na każdej pozycji | Pole `contextID` w każdym modelu i filtrowanie | — | Zmiana każdego modelu i 100+ miejsc filtrowania; jeden przeoczony filtr = przeciek danych firmy do prywatnych |

Użytkownik wybrał A (jeden użytkownik, brak potrzeby udostępniania).

## Projekt

### Model

```swift
enum FinanceContextKind: String, Codable { case personal, soleProprietorship, limitedCompany }

struct FinanceContext: Identifiable, Codable {
    var id: String
    var name: String            // np. „Prywatny / rodzinny”, „JDG — …”, „… sp. z o.o.”
    var kind: FinanceContextKind
    var document: BudgetDocument
}

struct MoneyMapFile: Codable {
    var formatVersion: Int      // 2
    var contexts: [FinanceContext]
}
```

- Dokładnie jeden kontekst `personal`; nie można go usunąć ani zmienić jego rodzaju (nazwę można). Może być wiele kontekstów JDG i spółek.
- Rodzaj kontekstu jest zapisywany już teraz, bo kolejne kroki (udziały, ekspozycja, raport kasowy) od niego zależą.
- Kolejność kontekstów: prywatny pierwszy, pozostałe w kolejności utworzenia.

### Format pliku i migracja

- Odczyt: jeśli plik ma `formatVersion` i `contexts`, czytamy nowy format; w przeciwnym razie dekodujemy stary `BudgetDocument` i opakowujemy go w kontekst `personal` o nazwie „Prywatny / rodzinny”.
- Istniejące migracje i importy (`migrateLegacyIncome`, import złota, srebro, alokacje, katalog akcji, poprawka kursu National Grid, import historii wpływów z inwestycji z katalogu danych prywatnych) działają tylko na kontekście prywatnym — tam są dane, których dotyczą.
- Plik jest zapisywany w nowym formacie od razu po wczytaniu starego (jak dzisiejsze migracje). Użytkownik ma jeden Mac, więc nie ma starszej wersji, którą by to zablokowało.
- Przed tym zapisem aplikacja tworzy kopię zapasową starego pliku w lokalnym katalogu kopii na tym Macu — także wtedy, gdy plik jest w folderze iCloud (dziś kopia przy migracji powstaje tylko dla pliku lokalnego; tę lukę trzeba zamknąć).
- Plik startowy (`seed.json`) pozostaje w starym formacie i jest opakowywany tak samo.
- Starsza wersja aplikacji nie odczyta nowego pliku (zgłosi błąd i zablokuje edycję, nie nadpisze go). To akceptowalne: jeden użytkownik, jeden Mac; warto to napisać w README.
- Kopie konfliktów i odzyskiwania są zapisywane w nowym formacie.
- Planowana jest aplikacja na iOS czytająca ten sam plik z iCloud Drive. Nowy format jest jej kontraktem: modele (`MoneyMapFile`, `FinanceContext`) i ich kodowanie nie mogą zależeć od AppKit/macOS. Sama aplikacja iOS nie należy do tego kroku.

### Sklep (`BudgetStore`)

- Sklep trzyma `MoneyMapFile` i identyfikator aktywnego kontekstu. `store.document` pozostaje API dla widoków i wskazuje dokument aktywnego kontekstu (odczyt i zapis), więc widoki nie wymagają zmian.
- Zapis zawsze zapisuje cały plik ze wszystkimi kontekstami; wykrywanie zmian, konfliktów i zapis w tle działają na całym pliku.
- **Izolacja operacji asynchronicznych:** każda operacja, która po `await` zmienia dokument (ceny złota/srebra/kryptowalut/akcji, kursy, dywidendy, kursy dla wpływów z inwestycji, sprawdzanie obserwowanych cen), musi zapisać wynik do kontekstu, w którym ją rozpoczęto, albo go odrzucić — nigdy do kontekstu aktywnego w chwili zakończenia. Wybór mechanizmu należy do wykonawcy (np. przechwycenie `contextID` przy starcie i zapis przez nie; lub anulowanie i odrzucenie wyników przy przełączeniu). Stany „w toku”/błędy w UI są per kontekst albo czyszczone przy przełączeniu.
- **Obserwowane ceny (powiadomienia w tle):** monitorowanie sprawdza obserwacje we wszystkich kontekstach, a nie tylko w aktywnym, żeby przełączenie się do spółki nie wyłączało powiadomień o prywatnych aktywach. Odświeżone ceny i stan alertów są zapisywane w kontekście, do którego należy obserwacja, i tylko tam. Gdy kontekstów jest więcej niż jeden, treść powiadomienia zaczyna się od nazwy kontekstu (np. „Prywatny / rodzinny: …”). *(decyzja projektanta)*
- Automatyczne pobieranie cen przy wejściu do widoku działa jak dziś, w aktywnym kontekście.

### Aktywny kontekst

- Zapamiętywany na tym Macu (`UserDefaults`), nie w pliku. Domyślnie kontekst prywatny; jeśli zapamiętanego kontekstu nie ma w pliku (np. usunięty na innym Macu), wybierany jest prywatny.
- Przełączenie jest niemożliwe, gdy edycja jest zablokowana (błąd odczytu, konflikt), jak inne zmiany danych.

### Interfejs

```
┌───────────────────────────┐
│ ▾ Prywatny / rodzinny     │  ← menu: lista kontekstów z ikoną rodzaju,
├───────────────────────────┤     „Dodaj kontekst…”, „Zarządzaj kontekstami…”
│ Przegląd                  │
│ Wartość netto             │
│ Wydatki                   │
│ …                         │
│ Ustawienia                │
└───────────────────────────┘
```

- Przełącznik na górze paska bocznego, z nazwą i ikoną rodzaju aktywnego kontekstu.
- „Dodaj kontekst…”: arkusz z nazwą i rodzajem (JDG / spółka z o.o.); nowy kontekst ma pusty dokument tworzony w kodzie, z bieżącym miesiącem, i od razu staje się aktywny. Nie korzysta z `seed.json`, bo plik startowy może pochodzić z katalogu danych prywatnych. *(decyzja projektanta)*
- „Zarządzaj kontekstami…” (także w Ustawieniach): zmiana nazwy; usunięcie kontekstu innego niż prywatny z potwierdzeniem, że dane zostaną usunięte bezpowrotnie (nazwa kontekstu w treści potwierdzenia).
- Po przełączeniu aplikacja zostaje w tej samej sekcji, jeśli to możliwe.
- Dostępność: przełącznik obsługiwany klawiaturą i z etykietą VoiceOver „Kontekst: <nazwa>”.

## Kryteria sukcesu

1. Po uruchomieniu na istniejącym pliku: kontekst „Prywatny / rodzinny” pokazuje dokładnie te same dane i sumy co przed zmianą (test: zakodowany `BudgetDocument` = dokument kontekstu prywatnego po migracji; ręcznie: przegląd i wartość netto bez zmian).
2. Kopia zapasowa starego pliku powstaje lokalnie przed pierwszym zapisem w nowym formacie — dla pliku lokalnego i dla pliku w folderze iCloud (test).
3. Nowy kontekst JDG/spółki startuje pusty; dane wprowadzone w nim nie pojawiają się w żadnym widoku ani sumie innego kontekstu i odwrotnie.
4. Zapis → odczyt pliku z kilkoma kontekstami odtwarza je bez strat (test).
5. Pobieranie cen rozpoczęte w kontekście A i zakończone po przełączeniu na B nie zmienia B (test z opóźnionym klientem cen).
6. Obserwowane ceny z kontekstu prywatnego są sprawdzane, gdy aktywna jest spółka; zmiany trafiają tylko do kontekstu prywatnego (test).
7. Nie da się usunąć kontekstu prywatnego; usunięcie innego wymaga potwierdzenia.
8. Działa z plikiem w folderze iCloud Drive (zapis, konflikty, blokada) jak dotąd; istniejące testy przechowywania przechodzą.
9. Cały obecny zestaw testów (`./scripts/test.sh`) przechodzi.

## Pozostawione wykonawcy

- Mechanizm izolacji operacji asynchronicznych (byle spełniał kryterium 5).
- Dokładna postać menu przełącznika i arkuszy, w zgodzie z obecnym stylem aplikacji.
- Struktura plików i podział na commity.
- Aktualizacja testów, które dekodują `budget.json` jako pojedynczy `BudgetDocument`, do nowego formatu.
- Przy nieudanym zapisie wycofanie stanu całego pliku (wszystkich kontekstów), tak jak dziś dla dokumentu.

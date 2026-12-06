# MoneyMap - Domain Model Blueprint

## Glowne pojecia

### User

Wlasciciel danych. Wszystkie prywatne dane finansowe musza byc przypisane do `userId`.

### Portfolio

Logiczny zbior aktywow i zobowiazan. Na start uzytkownik moze miec jeden portfel. W przyszlosci mozna dodac wiele portfeli, np. osobisty, rodzinny, emerytalny.

### Account

Miejsce, w ktorym znajduje sie aktywo lub zobowiazanie:

- konto bankowe,
- rachunek maklerski,
- portfel krypto,
- sejf,
- nieruchomosc,
- inne miejsce przechowywania.

### Asset

Opis instrumentu lub rzeczy, ktora ma wartosc. Przyklady:

- Apple stock,
- Vanguard ETF,
- physical gold,
- apartment,
- cash PLN,
- Bitcoin.

Asset nie powinien przechowywac informacji, ile uzytkownik posiada. Do tego sluzy `Holding`.

### Holding

Informacja, ile danego aktywa uzytkownik posiada w konkretnym koncie lub portfelu.

Przyklady:

- 10 akcji Apple,
- 2.5 uncji zlota,
- 10000 PLN gotowki,
- 0.25 BTC.

### PricePoint

Cena aktywa w danym momencie.

Przyklady:

- AAPL = 210 USD dnia 2026-06-27,
- gold ounce = 2300 USD dnia 2026-06-27,
- BTC = 65000 USD dnia 2026-06-27.

### Liability

Zobowiazanie zmniejszajace majatek netto.

Przyklady:

- kredyt hipoteczny,
- karta kredytowa,
- pozyczka,
- podatek do zaplaty.

### ValuationSnapshot

Zapis wartosci portfela w konkretnym dniu lub momencie.

Snapshot powinien umozliwic odtworzenie historii nawet wtedy, gdy pozniejsze ceny aktywow sie zmienia.

### Transaction

Zdarzenie zmieniajace stan posiadania.

Przyklady:

- deposit,
- withdrawal,
- buy,
- sell,
- transfer,
- dividend,
- interest,
- fee,
- liability payment.

W MVP transakcje moga byc uproszczone albo odlozone, ale model powinien je przewidywac.

### ForecastScenario

Zestaw zalozen do prognozy.

Przyklady:

- gotowka: 2% rocznie,
- akcje: 6% rocznie,
- nieruchomosci: 3% rocznie,
- zloto: 1% rocznie,
- inflacja: 3% rocznie.

## Klasy aktywow

Pierwsze klasy:

- cash,
- stock,
- etf,
- bond,
- crypto,
- precious_metal,
- real_estate,
- pension,
- private_investment,
- collectible,
- other.

## Waluty i wartosci pieniezne

Wartosci finansowe powinny byc przechowywane jako precyzyjne liczby decimal albo jako integer w najmniejszej jednostce, z osobna waluta.

Nie nalezy uzywac floatow do pieniedzy.

Minimalny model pieniadza:

```txt
Money
  amount
  currency
```

## Relacje wysokiego poziomu

```txt
User
  -> Portfolio
    -> Account
    -> Holding
      -> Asset
    -> Liability
    -> ValuationSnapshot
    -> ForecastScenario

Asset
  -> PricePoint
```

## Minimalne pola techniczne

Glowne tabele powinny miec:

- `id` jako UUID,
- `userId` tam, gdzie dane sa prywatne,
- `createdAt`,
- `updatedAt`.

Dla przyszlej synchronizacji warto rozwazyc:

- `deletedAt` dla soft delete,
- `version` lub `revision`,
- `clientMutationId` dla idempotentnych zapisow z aplikacji klienckich.

## Decyzja na MVP

MVP moze zaczac od prostszego modelu:

- `User`,
- `Portfolio`,
- `Asset`,
- `Holding`,
- `Liability`,
- `ValuationSnapshot`.

`Transaction`, `PricePoint` i `ForecastScenario` mozna dodac jako nastepny krok, ale model powinien byc zaprojektowany tak, aby ich pozniejsze dodanie nie wymuszalo przebudowy calej aplikacji.

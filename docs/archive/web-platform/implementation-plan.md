# MoneyMap - Basic Implementation Plan

## Cel

Celem podstawowej implementacji jest uruchomienie webowej wersji MoneyMap, w ktorej uzytkownik moze:

- zalogowac sie,
- dodac aktywa,
- dodac zobowiazania,
- zobaczyc aktualny majatek netto,
- zobaczyc prosty podzial majatku,
- zapisac historyczny snapshot wartosci.

To nie jest jeszcze pelna aplikacja inwestycyjna. To fundament, ktory ma byc latwy do rozwijania.

## Decyzje startowe

Rekomendowane decyzje dla pierwszej implementacji:

- monorepo: pnpm workspaces albo Turborepo,
- web: Next.js App Router,
- jezyk: TypeScript,
- UI: shadcn/ui, Tailwind CSS, Radix UI, lucide-react,
- baza: PostgreSQL,
- ORM: Prisma,
- walidacja: Zod,
- auth: Better Auth, Auth.js albo Clerk,
- wykresy: Recharts.

Rekomendacja praktyczna na start:

- `Next.js + PostgreSQL + Prisma + Zod + shadcn/ui`.

Prisma jest wybranym ORM dla MoneyMap. Priorytetem jest szybki start, wygodne migracje, czytelny model danych i dobre wsparcie TypeScript.

## Proponowana struktura repo

```txt
apps/
  web/

packages/
  domain/
  database/
  validation/
  ui/
  config/

docs/
  product.md
  architecture.md
  domain-model.md
  design.md
  roadmap.md
  implementation-plan.md

infra/
  docker/
```

## Etap 1 - Scaffold projektu

Zakres:

- utworzenie monorepo,
- utworzenie `apps/web`,
- konfiguracja TypeScript,
- konfiguracja ESLint i Prettier,
- konfiguracja Tailwind CSS,
- instalacja shadcn/ui,
- dodanie podstawowego layoutu aplikacji,
- dodanie lokalnego PostgreSQL przez Docker Compose.

Wynik:

- aplikacja web uruchamia sie lokalnie,
- jest gotowy pusty dashboard,
- jest dzialajaca konfiguracja bazy.

## Etap 2 - Paczki wspolne

Zakres:

- `packages/domain` na czysta logike finansowa,
- `packages/validation` na schematy Zod,
- `packages/database` na schemat bazy i klienta,
- `packages/ui` na wspolne komponenty lub wrappery shadcn,
- `packages/config` na wspolna konfiguracje TypeScript/ESLint.

Pierwsze funkcje w `domain`:

- `calculateNetWorth`,
- `calculateAssetTotal`,
- `calculateLiabilityTotal`,
- `groupHoldingsByAssetClass`,
- `calculateAllocation`.

Wynik:

- logika liczenia majatku nie jest zamknieta w komponentach React,
- te same funkcje bedzie mozna pozniej uzyc w mobile/desktop.

## Etap 3 - Model bazy MVP

Minimalne tabele:

```txt
users
portfolios
accounts
assets
holdings
liabilities
valuation_snapshots
```

Minimalne pola wspolne:

```txt
id UUID
userId UUID
createdAt timestamp
updatedAt timestamp
deletedAt timestamp nullable
```

Pola domenowe:

```txt
portfolios
  name
  baseCurrency

accounts
  portfolioId
  name
  type
  currency

assets
  name
  symbol nullable
  assetClass
  currency
  unit

holdings
  portfolioId
  accountId nullable
  assetId
  quantity
  manualUnitPrice nullable
  manualValue nullable
  valuationDate

liabilities
  portfolioId
  name
  type
  outstandingAmount
  currency
  interestRate nullable
  dueDate nullable

valuation_snapshots
  portfolioId
  totalAssets
  totalLiabilities
  netWorth
  currency
  snapshotDate
  source
```

Uwaga: wartosci pieniezne powinny byc `decimal`, nie `float`.

## Etap 4 - Auth i izolacja danych

Zakres:

- rejestracja,
- logowanie,
- sesja,
- ochrona dashboardu,
- automatyczne tworzenie pierwszego portfolio,
- filtrowanie wszystkich zapytan przez `userId`.

Wynik:

- kazdy uzytkownik widzi tylko swoje dane,
- aplikacja jest gotowa pod synchronizacje wielu klientow przez API.

## Etap 5 - UI shell

Podstawowy layout:

```txt
Sidebar
  Dashboard
  Assets
  Liabilities
  Snapshots
  Forecasts
  Settings

Top bar
  Portfolio selector
  Date range
  Add button
```

Widoki:

- `/dashboard`,
- `/assets`,
- `/liabilities`,
- `/snapshots`,
- `/settings`.

Komponenty:

- `AppSidebar`,
- `AppTopbar`,
- `MetricCard`,
- `NetWorthChart`,
- `AllocationChart`,
- `AssetClassTable`,
- `EmptyState`,
- `MoneyValue`.

## Etap 6 - Manual assets

Zakres:

- lista aktywow/holdingow,
- formularz dodawania aktywa,
- formularz edycji aktywa,
- usuwanie lub soft delete,
- wybor klasy aktywa,
- reczna wartosc lub ilosc + cena jednostkowa.

MVP powinno obsluzyc:

- cash,
- stock,
- etf,
- crypto,
- precious_metal,
- real_estate,
- other.

Wynik:

- uzytkownik moze wprowadzic swoj aktualny majatek po stronie aktywow.

## Etap 7 - Manual liabilities

Zakres:

- lista zobowiazan,
- formularz dodawania zobowiazania,
- formularz edycji zobowiazania,
- typ zobowiazania,
- aktualna kwota pozostala do splaty.

MVP powinno obsluzyc:

- mortgage,
- loan,
- credit_card,
- tax,
- other.

Wynik:

- net worth uwzglednia dlugi i zobowiazania.

## Etap 8 - Dashboard MVP

Zakres:

- aktualny net worth,
- suma aktywow,
- suma zobowiazan,
- zmiana od ostatniego snapshotu,
- alokacja wedlug klas aktywow,
- tabela klas aktywow,
- lista ostatnich zmian lub ostatnich snapshotow.

Wynik:

- uzytkownik widzi glowna wartosc produktu po zalogowaniu.

## Etap 9 - Snapshoty

Zakres:

- reczne utworzenie snapshotu,
- lista snapshotow,
- wykres net worth w czasie,
- porownanie aktualnej wartosci z poprzednim snapshotem.

Wynik:

- aplikacja pokazuje progres, a nie tylko aktualny stan.

## Etap 10 - Podstawowe prognozy

Zakres:

- formularz zalozen wzrostu rocznego dla klas aktywow,
- horyzont prognozy, np. 1, 5, 10, 20 lat,
- prosty wykres prognozy,
- informacja, ze to scenariusz oparty o zalozenia uzytkownika.

Wynik:

- uzytkownik widzi orientacyjny kierunek majatku.

## Priorytet implementacji

Kolejnosc prac:

1. Scaffold i konfiguracja.
2. Baza danych.
3. Auth.
4. Domain functions.
5. Layout aplikacji.
6. Assets.
7. Liabilities.
8. Dashboard.
9. Snapshoty.
10. Prognozy.

## Pierwszy milestone

Milestone 1 jest zakonczony, gdy:

- aplikacja uruchamia sie lokalnie,
- uzytkownik moze sie zalogowac,
- uzytkownik moze dodac aktywo,
- uzytkownik moze dodac zobowiazanie,
- dashboard pokazuje net worth,
- dane sa zapisane w PostgreSQL,
- podstawowe obliczenia sa w `packages/domain`.

## Rzeczy celowo odlozone

Nie robic w pierwszym milestone:

- integracji z brokerami,
- automatycznych cen rynkowych,
- importow CSV,
- aplikacji mobile,
- aplikacji desktop,
- pelnego offline sync,
- zaawansowanych prognoz,
- portfeli wspoldzielonych.

## Pytania przed scaffoldem

Do ustalenia przed rozpoczeciem kodowania:

- potwierdzenie konfiguracji Prisma i PostgreSQL,
- Better Auth, Auth.js czy Clerk?
- pnpm workspaces czy Turborepo od razu?
- Czy transakcje wchodza do MVP, czy dopiero po snapshotach?
- Czy pierwsza wersja ma byc tylko po angielsku, tylko po polsku, czy przygotowana pod i18n?

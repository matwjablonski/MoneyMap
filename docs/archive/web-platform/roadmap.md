# MoneyMap - Roadmap

## Phase 0 - Planning

Cel: ustalic kierunek przed kodem.

- opis produktu,
- architektura,
- model domenowy,
- kierunek wizualny i UI stack,
- plan podstawowej implementacji,
- decyzja o stacku,
- decyzja o sposobie autoryzacji,
- decyzja o pierwszym zakresie MVP.

## Phase 1 - Project Scaffold

Cel: postawic techniczny fundament.

- monorepo,
- aplikacja web,
- paczki `domain`, `validation`, `database`, `ui`,
- konfiguracja TypeScript,
- linting i formatting,
- podstawowy Docker dla PostgreSQL,
- pierwsza migracja bazy.

## Phase 2 - Auth and User Data

Cel: kazdy uzytkownik ma swoje dane.

- rejestracja,
- logowanie,
- sesja,
- ochrona endpointow,
- przypisanie danych do `userId`,
- podstawowe testy dostepu do danych.

## Phase 3 - Manual Net Worth MVP

Cel: uzytkownik moze recznie policzyc majatek netto.

- tworzenie portfela,
- dodawanie kont,
- dodawanie aktywow,
- dodawanie holdingow,
- dodawanie zobowiazan,
- aktualny net worth,
- podzial wedlug klas aktywow,
- podstawowy dashboard.

## Phase 4 - History

Cel: widziec zmiane majatku w czasie.

- snapshoty wartosci,
- wykres majatku netto,
- historia aktywow i zobowiazan,
- reczne snapshoty,
- opcjonalne automatyczne snapshoty dzienne lub tygodniowe.

## Phase 5 - Forecasts

Cel: prosta prognoza przyszlosci.

- scenariusz bazowy,
- roczne zalozenia wzrostu dla klas aktywow,
- wykres prognozy,
- porownanie obecnego trendu z prognoza.

## Phase 6 - Market Data

Cel: ograniczyc reczne aktualizowanie cen.

- integracja cen akcji i ETF,
- integracja cen krypto,
- integracja cen metali,
- cache cen,
- kursy walut,
- obsluga braku danych.

## Phase 7 - Mobile and Desktop Readiness

Cel: przygotowac wiele aplikacji klienckich.

- stabilizacja API,
- dokumentacja endpointow,
- shared validation,
- wspolna logika domenowa,
- endpointy do pobierania zmian od wskazanego czasu,
- podstawowe strategie konfliktow.

## Phase 8 - Mobile

Cel: aplikacja mobilna korzystajaca z tego samego API.

- Expo/React Native,
- logowanie,
- dashboard,
- dodawanie i edycja danych,
- cache lokalny,
- podstawowy background refresh.

## Phase 9 - Desktop

Cel: aplikacja desktopowa korzystajaca z tego samego API.

- Tauri,
- reuse UI tam, gdzie ma sens,
- eksport danych,
- lepsze widoki analityczne.

## Najblizsza decyzja

Przed scaffoldem trzeba zdecydowac:

- Next.js API czy osobny backend,
- konfiguracja Prisma i PostgreSQL,
- sposob auth,
- czy MVP ma miec transakcje od razu, czy tylko aktualne stany i snapshoty.

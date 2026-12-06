# MoneyMap - Architecture Blueprint

## Kierunek architektury

Rekomendowana architektura na start to modularny monolit z API i PostgreSQL jako centralna baza danych.

```txt
Web App
   |
   v
Backend API
   |
   v
PostgreSQL
```

W przyszlosci:

```txt
Web App      Mobile App      Desktop App
   |             |               |
   +-------------+---------------+
                 |
                 v
             Backend API
                 |
                 v
             PostgreSQL
```

## Proponowany stack

Rekomendowany stack bazowy:

- TypeScript,
- Next.js dla aplikacji web,
- PostgreSQL jako baza danych,
- Prisma jako warstwa bazy,
- Zod do walidacji danych,
- React Query albo podobny mechanizm do pracy z danymi po stronie klienta,
- Recharts, Visx albo podobna biblioteka do wykresow.

Docelowo:

- Expo/React Native dla mobile,
- Tauri dla desktop,
- Redis i kolejki dopiero gdy beda potrzebne joby w tle,
- zewnetrzne API cen aktywow jako osobne integracje.

## Struktura repo

Docelowa struktura:

```txt
apps/
  web/
  mobile/
  desktop/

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

## Warstwy

### Domain

`packages/domain` powinien zawierac logike biznesowa niezalezna od frameworka:

- liczenie majatku netto,
- wyceny portfela,
- podzial na klasy aktywow,
- prognozy,
- reguly walutowe,
- normalizacje wartosci finansowych.

Ta paczka nie powinna wiedziec nic o React, Next.js ani bazie danych.

### Validation

`packages/validation` powinien zawierac schematy wejscia i wyjscia:

- formularze,
- requesty API,
- walidacje komend domenowych.

Zod pozwoli uzywac tych samych typow i reguly walidacji po stronie klienta i backendu.

### Database

`packages/database` powinien zawierac:

- schema bazy,
- migracje,
- klienta bazy,
- mapowanie rekordow na modele domenowe, jesli bedzie potrzebne.

### API

API powinno byc stabilna granica dla web, mobile i desktop. Nie powinno ujawniac wewnetrznych szczegolow bazy danych.

Poczatkowo wystarczy klasyczny request/response. Real-time sync nie jest potrzebny w MVP.

## Synchronizacja

Na start synchronizacja jest prosta:

1. Aplikacja wysyla zmiane do API.
2. API zapisuje zmiane w PostgreSQL.
3. Inne aplikacje pobieraja aktualne dane z API.

Wymagania pod przyszly sync:

- wszystkie glowne rekordy maja UUID,
- wszystkie rekordy uzytkownika maja `userId`,
- rekordy maja `createdAt` i `updatedAt`,
- wartosci historyczne nie sa nadpisywane bez potrzeby,
- API pozwala pobierac dane zmienione od wskazanego czasu,
- operacje zapisu powinny byc idempotentne tam, gdzie to ma sens.

## Offline pozniej

Tryb offline mozna dodac po MVP przez lokalna baze w mobile/desktop:

```txt
Local DB
   |
   v
Sync Engine
   |
   v
Backend API
```

Najtrudniejsza czesc offline to konflikty. Dla MoneyMap wiele konfliktow mozna ograniczyc, bo uzytkownik zwykle edytuje dane samodzielnie, a snapshoty i transakcje moga byc traktowane jako zdarzenia dopisywane, nie stale nadpisywane.

## Bezpieczenstwo

Od startu:

- uwierzytelnianie uzytkownika,
- `userId` jako filtr dostepu do danych,
- walidacja wszystkich danych wejsciowych,
- brak floatow dla wartosci pienieznych,
- logowanie zdarzen technicznych bez wrazliwych danych finansowych.

Pozniej:

- szyfrowanie wybranych pol,
- audyt dostepu,
- eksport danych,
- usuwanie konta i danych.

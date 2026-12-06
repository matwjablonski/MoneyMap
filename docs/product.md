# MoneyMap - Product Blueprint

## Cel produktu

MoneyMap to aplikacja do monitorowania majatku netto uzytkownika. Ma pomagac odpowiedziec na trzy pytania:

- ile aktualnie wynosi moj majatek netto,
- z czego ten majatek sie sklada,
- jak zmienia sie w czasie i dokad moze zmierzac.

Produkt powinien byc prosty w codziennym uzyciu, ale zaprojektowany tak, aby w przyszlosci obsluzyc web, mobile i desktop z synchronizacja danych.

## Grupa docelowa

Pierwsza wersja jest kierowana do osob, ktore chca swiadomie monitorowac majatek w wielu klasach aktywow:

- gotowka i konta bankowe,
- akcje,
- ETF-y,
- obligacje,
- zloto i metale szlachetne,
- krypto,
- nieruchomosci,
- emerytura i konta inwestycyjne,
- inne aktywa,
- zobowiazania, np. kredyt hipoteczny lub pozyczki.

## Glowne zalozenia

- Cloud-first: backend i baza danych sa zrodlem prawdy.
- Web app jako pierwsza aplikacja kliencka.
- Mobile i desktop korzystaja pozniej z tego samego API.
- Dane sa przypisane do uzytkownika od pierwszej wersji.
- MVP wspiera reczne wpisywanie danych.
- Automatyczne pobieranie cen aktywow moze wejsc pozniej.
- Historia wartosci jest wazniejsza niz tylko aktualny stan.

## MVP

Pierwsza wersja powinna zawierac:

- rejestracje i logowanie uzytkownika,
- tworzenie portfela,
- dodawanie aktywow,
- dodawanie zobowiazan,
- reczne ustawianie wartosci lub ilosci aktywa,
- widok aktualnego majatku netto,
- podzial majatku wedlug klas aktywow,
- historyczne snapshoty wartosci,
- podstawowy wykres majatku w czasie,
- prosta prognoze na podstawie zalozen wzrostu.

## Poza MVP

Funkcje odlozone na pozniej:

- automatyczne ceny akcji, ETF, krypto i metali,
- import transakcji z brokera lub banku,
- wielowalutowosc z automatycznymi kursami,
- tryb offline,
- synchronizacja w tle,
- aplikacja mobilna,
- aplikacja desktopowa,
- portfele rodzinne lub wspoldzielone,
- zaawansowane prognozy, np. scenariusze lub Monte Carlo,
- szyfrowanie wybranych danych po stronie klienta.

## Zasada projektowa

MoneyMap powinien unikac laczenia danych o posiadaniu aktywa z jego aktualna cena. Przykład:

- `Holding`: uzytkownik posiada 10 jednostek danego aktywa.
- `PricePoint`: aktywo ma cene X danego dnia.
- `ValuationSnapshot`: portfel ma wartosc Y danego dnia.

Ten podzial pozwala liczyc historie, aktualna wartosc i prognozy bez przebudowy modelu danych.

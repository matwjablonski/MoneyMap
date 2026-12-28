# MoneyMap - Design Blueprint

## Kierunek wizualny

MoneyMap powinien wygladac jak spokojne, profesjonalne narzedzie finansowe. Priorytetem jest czytelnosc danych, szybkie porownywanie wartosci i przewidywalna nawigacja.

Nie jest to landing page ani aplikacja lifestyle. Pierwszy ekran po zalogowaniu powinien byc funkcjonalnym dashboardem.

## Rekomendowany UI stack

Rekomendowany stack:

- shadcn/ui,
- Tailwind CSS,
- Radix UI,
- lucide-react,
- Recharts.

Opcjonalnie pozniej:

- Tremor dla wybranych komponentow dashboardowych lub chartowych,
- TanStack Table dla bardziej zaawansowanych tabel.

## Dlaczego shadcn/ui

shadcn/ui jest najlepszym wyborem na start, bo:

- daje dobre wizualne domysly,
- komponenty trafiaja do repo jako kod, ktory mozemy edytowac,
- dobrze pasuje do Next.js i Tailwind CSS,
- bazuje na dostepnych prymitywach Radix UI,
- latwo utrzymac spojny design system,
- dobrze nadaje sie do pracy z agentem, bo komponenty sa lokalnie w kodzie.

Alternatywa: Mantine. Jest dobrym wyborem, jezeli priorytetem byloby szybkie dostanie pelnej biblioteki komponentow bez budowania wlasnej warstwy UI. Dla MoneyMap lepsza jest jednak wieksza kontrola i prostsze dostosowanie komponentow.

## Charakter interfejsu

Interfejs powinien byc:

- spokojny,
- informacyjny,
- gesty, ale nie przeciazony,
- przewidywalny,
- zoptymalizowany pod szybkie skanowanie danych,
- dobry na desktopie i czytelny na mobile.

Nalezy unikac:

- duzych sekcji hero po zalogowaniu,
- dekoracyjnych gradientow,
- losowych ozdobnych elementow,
- nadmiaru kart w kartach,
- zbyt duzej typografii w panelach roboczych,
- kolorow bez znaczenia semantycznego.

## Kolory

Bazowy wyglad:

- neutralne tlo,
- jasny i ciemny motyw,
- delikatne obramowania,
- kolor jako informacja, nie dekoracja.

Semantyka kolorow:

- zielony: wzrost, dodatni wynik, zysk,
- czerwony: spadek, strata, zobowiazania,
- niebieski: cash, banki, stabilne wartosci,
- amber/gold: zloto i metale,
- szary: dane pomocnicze, neutralne elementy,
- fioletowy i rozowy: uzywac oszczednie albo wcale.

## Layout aplikacji

Desktop:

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
  Add action

Main content
  Summary metrics
  Net worth chart
  Allocation chart
  Asset class breakdown
  Recent changes
```

Mobile:

```txt
Top summary
Tabs
  Overview
  Assets
  Forecast

Chart
Asset list
Primary add action
```

## Pierwszy dashboard

Pierwszy ekran po zalogowaniu powinien pokazac:

- aktualny majatek netto,
- zmiane miesiac do miesiaca,
- sume aktywow,
- sume zobowiazan,
- wykres majatku netto w czasie,
- alokacje wedlug klas aktywow,
- tabele klas aktywow,
- ostatnie snapshoty lub zmiany.

## Komponenty potrzebne od startu

Podstawowe komponenty:

- `Button`,
- `Card`,
- `Table`,
- `Tabs`,
- `Dialog`,
- `Sheet`,
- `Dropdown Menu`,
- `Select`,
- `Input`,
- `Form`,
- `Date Picker`,
- `Badge`,
- `Tooltip`,
- `Skeleton`,
- `Sidebar`,
- `Chart`.

Ikony powinny pochodzic z `lucide-react`, jezeli dana ikona istnieje w tej bibliotece.

## Zasady UX

- Dodawanie aktywa lub zobowiazania powinno byc dostepne z kazdego glownego widoku.
- Tabele musza byc czytelne i sortowalne tam, gdzie ma to sens.
- Formularze powinny jasno rozdzielac ilosc, walute, cene i date.
- Prognozy powinny pokazywac zalozenia, nie tylko wynik.
- Puste stany powinny prowadzic do nastepnej akcji, np. dodania pierwszego aktywa.
- Wartosci finansowe powinny byc formatowane konsekwentnie.

## Decyzja

MoneyMap uzywa shadcn/ui, Tailwind CSS, Radix UI, lucide-react i Recharts jako bazowego UI stacku.

Design ma byc spokojnym dashboardem finansowym, nie marketingowym produktem z dekoracyjna warstwa wizualna.

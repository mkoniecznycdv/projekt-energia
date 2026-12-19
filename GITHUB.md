# Jak wrzucamy projekt na GitHuba

Zasada: **każdy wrzuca swoje pliki ze swojego konta, przez swoją gałąź i Pull Request (PR)**. Nikt nie pushuje prosto na `main` (oprócz pierwszego commita Osoby 3, która zakłada repo). Akceptacja PR przez inną osobę nie jest wymagana, autor sam robi merge.

## Kto co wrzuca

| Etap | Osoba | Gałąź | Pliki |
|---|---|---|---|
| 1 | **Osoba 3** | `main` (pierwszy commit) | `.gitignore` |
| 2 | **Osoba 1** | `feature/infra` | `infra/deploy.sh`, `infra/lifecycle.json` |
| 2 | **Osoba 4** | `docs/konspekt` | `KONSPEKT.md`, `ZADANIA.md`, `GITHUB.md` |
| 2 | **Osoba 3** | `feature/bigquery-tabele` | `sql/00_setup.sql` |
| 2 | **Osoba 2** | `feature/ingest` | `functions/ingest/main.py`, `sources.py`, `requirements.txt` |
| 3 | **Osoba 2** | `feature/load-bronze` | `functions/load_bronze/main.py`, `requirements.txt`, `infra/backfill.sh` |
| 3 | **Osoba 3** | `feature/pipeline` | `sql/pipeline.sql` |
| 3 | **Osoba 4** | `feature/testy-jakosci` | `sql/data_quality.sql` |
| 4 | **każdy** | własna, np. `feature/walidacja-ingest` | swoje rozszerzenie z `ZADANIA.md` |

Etap 2 robicie równolegle, etap 3 po zmergowaniu etapu 2. **Przed wdrożeniem w GCP dany plik musi już być w `main`**, bo w Cloud Shell klonujecie repo z `main`. Najpierw musi wejść PR `feature/infra` Osoby 1, bo bez `deploy.sh` nikt nic nie wdroży.

---

## Krok 0: wszyscy, jednorazowo

1. Załóż konto na https://github.com (albo użyj swojego).
2. Wyślij swój login GitHub Osobie 3.
3. Ustaw w gicie **swoje** dane, żeby commity były podpisane Twoim kontem. Mail musi być ten sam co na GitHubie:
   ```bash
   git config --global user.name "Imię Nazwisko"
   git config --global user.email "twoj-mail-z-githuba@example.com"
   ```
4. Logowanie do GitHuba z terminala (Cloud Shell albo własny komputer):
   ```bash
   gh auth login
   ```
   Wybierz: GitHub.com → HTTPS → Login with a web browser i wpisz kod w przeglądarce.
   Jeśli nie masz `gh`: GitHub → Settings → Developer settings → Personal access tokens → **Generate new token (classic)** z uprawnieniem `repo`. Przy `git push` wpisujesz login i ten token zamiast hasła.

> Nie lubisz terminala? Na dole jest wersja „przez przeglądarkę”.

---

## Etap 1: Osoba 3 zakłada repo

1. GitHub → **New repository**: nazwa `projekt-energia`, **Private**, bez README.
2. Na swoim komputerze albo w Cloud Shell:
   ```bash
   mkdir projekt-energia && cd projekt-energia
   # wrzuć tu tylko: .gitignore
   git init -b main
   git add .
   git commit -m "start projektu: gitignore"
   git remote add origin https://github.com/<twoj-login>/projekt-energia.git
   git push -u origin main
   ```
3. **Settings → Collaborators → Add people**: dodaj loginy Osób 1, 2 i 4. Każdy musi zaakceptować zaproszenie z maila.
4. Ochrona gałęzi `main`. **Uwaga:** na darmowym koncie GitHub ochrona gałęzi w **prywatnym** repo nie działa. Do wyboru:
   - **Najlepiej:** załóż **GitHub Student Developer Pack** (https://education.github.com/pack, weryfikacja legitymacją albo mailem CDV). Dostajesz GitHub Pro za darmo i ochrona działa.
   - Albo zróbcie repo **publiczne** (w projekcie nie ma żadnych haseł ani kluczy).
   - Albo po prostu się umówcie, że nikt nie pushuje na `main`.

   Jeśli ochrona jest dostępna: **Settings → Branches → Add branch protection rule** (albo *Rules → Rulesets*):
   - Branch name pattern: `main`
   - ✅ Require a pull request before merging
   - ⬜ Require approvals: **odznaczone** (autor sam merguje swój PR)
5. Napisz na grupie, że repo jest gotowe, i podaj link.

---

## Etapy 2–4: jak wrzucić swoją część (każdy tak samo)

### 1. Pobierz repo (tylko pierwszy raz)
```bash
git clone https://github.com/<login-osoby-3>/projekt-energia.git
cd projekt-energia
```

### 2. Nowa gałąź od aktualnego `main`
```bash
git checkout main
git pull
git checkout -b feature/ingest      # nazwa gałęzi z tabeli
```

### 3. Wrzuć swoje pliki do folderu i zrób commit
Lepiej kilka mniejszych commitów niż jeden wielki, np. u Osoby 2:
```bash
git add functions/ingest/sources.py
git commit -m "ingest: pobieranie z api PSE z paginacja + pogoda z open-meteo"

git add functions/ingest/main.py functions/ingest/requirements.txt
git commit -m "ingest: funkcja http zapisujaca surowe dane do GCS"
```

### 4. Wypchnij gałąź
```bash
git push -u origin feature/ingest
```

### 5. Otwórz Pull Request
1. Wejdź na repo na GitHubie i kliknij żółty pasek **Compare & pull request**.
2. Tytuł np. `Funkcja ingest`. W opisie 2–3 zdania: co robi i jak przetestowałeś (np. „odpalone lokalnie `python3 sources.py 2026-11-13`, 96 rekordów cen”).
3. **Create pull request**.

### 6. Merge (robi autor PR)
1. Kliknij **Merge pull request → Confirm**, potem **Delete branch**.
2. U siebie:
   ```bash
   git checkout main
   git pull
   ```

### 7. Poprawki w otwartym PR
Na tej samej gałęzi:
```bash
git add <plik>
git commit -m "poprawki"
git push
```
PR zaktualizuje się sam.

---

## Wersja przez przeglądarkę (bez terminala)

Dobre np. dla Osoby 4 przy konspekcie:
1. Wejdź w repo na GitHubie → **Add file → Upload files**.
2. Przeciągnij pliki. Żeby trafiły do folderu (np. `sql/`), najpierw wejdź do tego folderu w repo albo przeciągnij cały folder.
3. Na dole wpisz opis commita i zaznacz **Create a new branch for this commit and start a pull request**, nazwa gałęzi z tabeli.
4. **Propose changes**, potem dalej jak w punkcie 5 powyżej.

Edycja istniejącego pliku: otwórz plik → ikona ołówka → po zmianach **Commit changes** → *Create a new branch…*.

---

## Zasady na cały projekt

- **Nigdy nie wrzucajcie** kluczy, haseł ani plików `.json` z kontami serwisowymi. Projekt ich nie potrzebuje, bo wszystko działa przez Cloud Shell i konto serwisowe w GCP.
- Przed nową gałęzią zawsze `git checkout main && git pull`.
- Jeden PR = jedna rzecz. Nie mieszajcie np. SQL z dashboardem.
- **Issues**: Osoba 4 zakłada zadania z `ZADANIA.md` i przypisuje osoby. W opisie PR wpisz `Closes #3`, a zadanie zamknie się samo po merge.
- Pod koniec dodajcie prowadzącą jako collaboratora (albo zróbcie repo publiczne), jeśli będzie chciała zajrzeć.

## Jak wyjdzie konflikt
Zdarza się, gdy dwie osoby zmieniły ten sam plik (np. `ZADANIA.md`):
```bash
git checkout main && git pull
git checkout twoja-galaz
git merge main
# popraw pliki oznaczone <<<<<<< ======= >>>>>>>, zostaw właściwą wersję
git add .
git commit -m "merge main"
git push
```
Jak nie wiesz, co zostawić, zawołaj autora drugiej zmiany.

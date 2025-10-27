#!/usr/bin/env bash
set -euo pipefail

# === Wykrycie właściwego użytkownika/katalogu ===
CALLER="${SUDO_USER:-$USER}"
CALLER_HOME="$(getent passwd "${CALLER}" | cut -d: -f6)"
if [ -z "${CALLER_HOME}" ]; then
  echo "❌ Nie można ustalić katalogu domowego dla użytkownika: ${CALLER}" >&2
  exit 1
fi
BASE_DIR="${CALLER_HOME}/neptunik"

# >>> EDYTUJ TYLKO TEN LINK PRZED URUCHOMIENIEM <<<
DOWNLOAD_URL="https://pub-e1b06c9c8c3f481d81fa9619f12d0674.r2.dev/image/v2/ubuntu_20-dr_neptune_prover-3.4.2.tar.gz"

# --- Automatyczne wyciągnięcie nazwy pliku i wersji z URL ---
ARCHIVE="$(basename "${DOWNLOAD_URL}")"                                        # np. ubuntu_20-dr_neptune_prover-3.4.2.tar.gz
NEW_VER="$(echo "${ARCHIVE}" | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+')"             # np. 3.4.2
if [ -z "${NEW_VER}" ]; then
  echo "❌ Nie udało się wyciągnąć numeru wersji z URL: ${DOWNLOAD_URL}" >&2
  exit 1
fi
NEW_DIR="${BASE_DIR}/dr_neptune_prover${NEW_VER}"

# Stara wersja (z symlinka current – informacyjnie)
OLD_VER="$(readlink -f "${BASE_DIR}/current" 2>/dev/null | sed -n 's/.*dr_neptune_prover\([0-9.]\+\)$/\1/p' || true)"
OLD_DIR="${BASE_DIR}/dr_neptune_prover${OLD_VER:-unknown}"

echo "==> 🔄 Aktualizacja Neptune: ${OLD_VER:-?} → ${NEW_VER}"
mkdir -p "${BASE_DIR}"
cd "${BASE_DIR}"

# 1) Zatrzymaj działającą wersję (bez wieszania)
if [ -L "${BASE_DIR}/current" ] || [ -d "${BASE_DIR}/current" ]; then
  echo "==> Zatrzymuję aktualną instancję (jeśli działa)..."
  ( cd "${BASE_DIR}/current" && (sudo -n ./stop_guesser.sh || sudo ./stop_guesser.sh) ) || true
  sleep 2
  if pgrep -f dr_neptune_prover >/dev/null 2>&1; then
    echo "⚠️  Miner nadal działa — wymuszam zatrzymanie (sudo pkill -9)"
    sudo pkill -9 -f dr_neptune_prover || true
  fi
fi

# 2) Pobierz nową paczkę
echo "==> Pobieram nową wersję z: ${DOWNLOAD_URL}"
rm -f "${ARCHIVE}"
wget -q --show-progress -O "${ARCHIVE}" "${DOWNLOAD_URL}"

# 3) Rozpakuj (czyść pozostałości po nieudanej próbie)
echo "==> Rozpakowuję ${ARCHIVE}..."
rm -rf dr_neptune_prover
tar -xzf "${ARCHIVE}"

# 4) Przenieś do katalogu wersji (usuń, jeśli istnieje)
rm -rf "${NEW_DIR}"
mv -T dr_neptune_prover "${NEW_DIR}"

# 5) Skopiuj inner_guesser.sh ze starej wersji (jeśli była)
if [ -f "${OLD_DIR}/inner_guesser.sh" ]; then
  echo "==> Kopiuję inner_guesser.sh z poprzedniej wersji..."
  cp -f "${OLD_DIR}/inner_guesser.sh" "${NEW_DIR}/inner_guesser.sh"
else
  echo "⚠️  Nie znaleziono ${OLD_DIR}/inner_guesser.sh — pomijam kopiowanie." >&2
fi

# 6) Prawa wykonywalne
chmod +x "${NEW_DIR}/dr_neptune_prover" || true
chmod +x "${NEW_DIR}/"*.sh || true

# 7) Podmień symlink 'current' (dla kompatybilności)
ln -sfn "${NEW_DIR}" "${BASE_DIR}/current"

# 8) Sprzątanie
rm -f "${ARCHIVE}"

# 9) Konfiguracja – tylko podgląd
echo "==> 📋 Odczytuję konfigurację z inner_guesser.sh..."
INNER_FILE="${NEW_DIR}/inner_guesser.sh"
RUN_TASKS="NIEZNANE"; ACCOUNT="NIEZNANE"
[ -f "${INNER_FILE}" ] && RUN_TASKS=$(grep -E '^export RUN_TASKS=' "${INNER_FILE}" | head -n 1 | cut -d'=' -f2- | tr -d '"') || true
[ -f "${INNER_FILE}" ] && ACCOUNT=$(grep -E '^accountname=' "${INNER_FILE}" | head -n 1 | cut -d'=' -f2- | tr -d '"') || true

echo ""
echo "======================="
echo "⚙️  AKTUALNA KONFIGURACJA:"
echo "export RUN_TASKS=${RUN_TASKS}"
echo "accountname=${ACCOUNT}"
echo "======================="
echo ""

# 10) Start z katalogu NOWEJ WERSJI + logi, a po ^C zostajesz w tym katalogu
echo "==> 🚀 Uruchamiam minera z katalogu: ${NEW_DIR}"
cd "${NEW_DIR}"

# Start jako root (tak jak chcesz)
sudo ./start_guesser.sh

# Tailing logu na żywo (przetrwa ^C bez wywalania skryptu)
sleep 2
echo "📜 Live log (guesser.log). Naciśnij Ctrl+C, aby zakończyć podgląd i zostać w ${NEW_DIR}."
set +e
sudo tail -n 100 -f guesser.log
TAIL_STATUS=$?
set -e
echo "🔚 Log tail zakończony (status: ${TAIL_STATUS}). Pozostajesz w: ${NEW_DIR}"

# ⬇️ To jest klucz: zastępujemy proces skryptu powłoką w NEW_DIR,
# tak aby po ^C nie wracać do ~/neptunik, tylko zostać tu.
if [ "${CALLER}" != "root" ]; then
  exec sudo -u "${CALLER}" -H bash -i
else
  exec bash -i
fi

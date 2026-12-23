#!/bin/sh
# Test d'intégration en 6 parties lancées EN MÊME TEMPS (6 serveurs, 6 mondes, 6 faux Ollama) : les mêmes étapes que
# run.sh, en moitié moins de temps. À préférer pendant le développement ; avant une livraison, `make itest` rejoue tout
# à la suite sur un seul monde (enchaînement des chantiers, sac d'Archi au 4e chantier).
# Usage : tests/integration/parties.sh ; code de sortie : nombre de parties en échec (0 = OK).
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
OUT="$ROOT/tests/_tmp"
mkdir -p "$OUT"
pids=""
for n in 1 2 3 4 5 6; do
	AMEBOTS_ITEST_PARTIE=$n "$ROOT/tests/integration/run.sh" > "$OUT/itest_p$n.out" 2>&1 &
	pids="$pids $!"
done
# shellcheck disable=SC2086
trap 'kill $pids 2>/dev/null' INT TERM
echecs=0 n=0
for pid in $pids; do
	n=$((n + 1))
	wait "$pid" || echecs=$((echecs + 1))
	echo "=== partie $n"
	cat "$OUT/itest_p$n.out"
done
if [ "$echecs" -eq 0 ]; then echo "PARTIES : OK (6/6)"; else echo "PARTIES : ÉCHEC ($echecs sur 6)"; fi
exit "$echecs"

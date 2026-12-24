#!/bin/sh
# Test d'intégration en 14 parties, trois serveurs à la fois (chacun son monde et son faux Ollama) : les mêmes étapes que
# run.sh, bien plus vite. À préférer pendant le développement ; avant une livraison, `make itest` rejoue tout à la suite
# sur un seul monde (enchaînement des chantiers, sac d'Archi au 4e chantier). Trois et pas dix : neuf serveurs d'un
# coup ralentissaient le moteur au point de dépasser les délais des étapes (constaté le 2026-12-23).
# Usage : tests/integration/parties.sh ; code de sortie : nombre de parties en échec (0 = OK).
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
OUT="$ROOT/tests/_tmp"
mkdir -p "$OUT"
echecs=0
for vague in "1 2 3" "4 5 6" "7 8 9" "10 11 12" "13 14"; do
	pids=""
	for n in $vague; do
		AMEBOTS_ITEST_PARTIE=$n "$ROOT/tests/integration/run.sh" > "$OUT/itest_p$n.out" 2>&1 &
		pids="$pids $!"
	done
	# shellcheck disable=SC2086
	trap 'kill $pids 2>/dev/null' INT TERM
	for pid in $pids; do wait "$pid" || echecs=$((echecs + 1)); done
	for n in $vague; do
		echo "=== partie $n"
		cat "$OUT/itest_p$n.out"
	done
done
if [ "$echecs" -eq 0 ]; then echo "PARTIES : OK (14/14)"; else echo "PARTIES : ÉCHEC ($echecs sur 14)"; fi
exit "$echecs"

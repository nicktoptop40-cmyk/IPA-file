#!/bin/bash
# Mostra os erros dos logs como anotações do GitHub.
shopt -s nullglob
for log in build/*.log; do
  erros=$(grep -E 'error:|Fatal error|\*\* .* FAILED' "$log" | sed "s#$PWD/##g" | sort -u | head -60 || true)
  test -n "$erros" || erros=$(tail -40 "$log")
  erros=${erros//'%'/'%25'}
  echo "::error title=$(basename "$log")::${erros//$'\n'/'%0A'}"
done

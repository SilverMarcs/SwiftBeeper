#!/bin/sh
# Run a Go command on the Matrix core with what the Xcode build uses: the
# prepared SDKSource (gitignored, so fresh worktrees lack it) and the required
# build tags. Example: Matrix/BuildTools/go.sh test ./internal/dispatch/
set -e
matrix=$(cd "$(dirname "$0")/.." && pwd)
python3 "$matrix/BuildTools/build.py" sdk
cd "$matrix"
case "${1:-}" in
  build|install|list|run|test|vet)
    command=$1
    shift
    exec go "$command" -tags goolm,sqlite_fts5 "$@" ;;
  *) exec go "$@" ;;
esac

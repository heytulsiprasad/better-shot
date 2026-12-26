#!/bin/bash
set -u
out="$(mktemp -d)"
failed=0
target="$(uname -m)-apple-macos$(python3 -c "import json; print(json.load(open('version.json'))['minimumOS'])")"

compile() {
    local src="$1" name extra=()
    name="$(basename "$src" .swift)"
    if [ -f "Tests/$name.sources" ]; then
        while IFS= read -r dep; do
            [ -n "$dep" ] && extra+=("$dep")
        done < "Tests/$name.sources"
    fi
    # This one compares many whole pictures, which takes minutes without optimization. Its assertions stay on.
    [ "$name" = ScrollShiftCheck ] && extra+=(-O -assert-config Debug)
    # The same, and its controller has the language settings of the app.
    [ "$name" = ScrollSessionCheck ] && extra+=(-O -assert-config Debug -swift-version 5 -default-isolation MainActor -enable-upcoming-feature NonisolatedNonsendingByDefault)
    # As in the app, an async function stays on the actor of its caller unless it says otherwise.
    [ "$name" = TextRecognitionCheck ] && extra+=(-enable-upcoming-feature NonisolatedNonsendingByDefault)
    swiftc -swift-version 6 -enable-actor-data-race-checks -target "$target" -o "$out/$name" "$src" "${extra[@]+"${extra[@]}"}" 2>"$out/$name.build"
}
export -f compile
export out target

# Compiling takes nearly all the time, so that part runs in parallel. The checks themselves
# share the pasteboard and preference domains, so they run one after another.
printf '%s\0' Tests/*Check.swift | xargs -0 -n 1 -P "$(sysctl -n hw.ncpu)" bash -c 'compile "$1"' _

for src in Tests/*Check.swift; do
    name="$(basename "$src" .swift)"
    if [ ! -x "$out/$name" ]; then
        echo "FAIL (build) $name"
        cat "$out/$name.build"
        failed=1
        continue
    fi
    if BETTERSHOT_TESTING=1 "$out/$name" >"$out/$name.run" 2>&1; then
        echo "PASS $name: $(tail -1 "$out/$name.run")"
    else
        echo "FAIL (run, exit $?) $name"
        cat "$out/$name.run"
        failed=1
    fi
done

if python3 -I scripts/check-sf-symbols.py . >"$out/SFSymbolsCheck.run" 2>&1; then
    echo "PASS SFSymbolsCheck: $(tail -1 "$out/SFSymbolsCheck.run")"
else
    echo "FAIL (run) SFSymbolsCheck"
    cat "$out/SFSymbolsCheck.run"
    failed=1
fi

if command -v node >/dev/null 2>&1 && [ -f bettershot-landing/scripts/share-check.mts ]; then
    if (cd bettershot-landing && node scripts/share-check.mts) >"$out/ShareOriginCheck.run" 2>&1; then
        echo "PASS ShareOriginCheck: $(tail -1 "$out/ShareOriginCheck.run")"
    else
        echo "FAIL (run) ShareOriginCheck"
        cat "$out/ShareOriginCheck.run"
        failed=1
    fi
fi

rm -rf "$out"
exit $failed

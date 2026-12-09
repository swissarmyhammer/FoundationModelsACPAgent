#!/bin/zsh
# check-pin-drift.sh: find pin drift between the root package graph and the
# graphs of the nested packages.
#
# Rule source: the decision of the lane coordinator of 2026-12-08, after the
# duplicate-target break (card ^310qqc6). IntegrationTests/Package.resolved
# pinned FoundationModelsExtras 52926218, a commit before Extras 55dc99b moved
# the targets `Marketplace` and `MarketplaceFixtures` to
# FoundationModelsMarketplaces. The root graph pinned a newer Extras, so the
# nested graph got two targets with each name and did not build. The rule: a
# nested package pins each package that the root also pins at the SAME
# revision as the root.
#
# Each Package.resolved is gitignored (see .gitignore), thus each one is local
# to one clone. Run this script after `swift package resolve` and before each
# build or test of a nested package.
#
# Usage: Scripts/check-pin-drift.sh [REPOSITORY]
#   REPOSITORY is the folder of the root package. The default is the parent
#   folder of this script.
#
# Exit status:
#   0  no drift, or the root Package.resolved does not exist.
#   1  a nested package pins a package of the root at a different revision.
#      The script writes one line for each such pin: the package, the root
#      revision and the nested revision.
#   2  a Package.resolved has no `pins` array that this script can read.

set -euo pipefail

# The nested packages that resolve their own graph. Each one depends on the
# root package by path (see their Package.swift files).
readonly nestedPackages=(IntegrationTests Benchmarks)

# The name of the lock file that SwiftPM writes at the root of each package.
readonly resolvedFileName=Package.resolved

# The exit status for drift, and for a lock file that this script cannot read.
readonly driftStatus=1
readonly unreadableStatus=2

# The macOS system jq. Using the full path keeps the result the same on each
# Mac, with or without a jq of a package manager on the PATH.
readonly jq=/usr/bin/jq

readonly repository=${1:-${0:A:h:h}}
readonly rootResolved=$repository/$resolvedFileName

# Writes one line `identity revision` for each pin of the lock file $1.
# Returns $unreadableStatus when the file has no `pins` array.
pinRevisions() {
    if ! $jq -e '.pins | arrays' $1 >/dev/null 2>&1; then
        print -u2 "error: $1 has no pins array that this script can read"
        return $unreadableStatus
    fi
    $jq -r '.pins[] | "\(.identity) \(.state.revision)"' $1
}

if [[ ! -f $rootResolved ]]; then
    print "$rootResolved does not exist: no root pins to compare. Run 'swift package resolve' at the root first."
    exit 0
fi

# Each read goes into a variable first, so that a file that this script
# cannot read stops it with $unreadableStatus.
rootLines=$(pinRevisions $rootResolved) || exit $unreadableStatus
typeset -A rootPins
for line in ${(f)rootLines}; do
    rootPins[${line%% *}]=${line#* }
done

driftCount=0
for nested in $nestedPackages; do
    nestedResolved=$repository/$nested/$resolvedFileName
    if [[ ! -f $nestedResolved ]]; then
        print "$nestedResolved does not exist: skipped."
        continue
    fi
    nestedLines=$(pinRevisions $nestedResolved) || exit $unreadableStatus
    for line in ${(f)nestedLines}; do
        identity=${line%% *}
        revision=${line#* }
        rootRevision=${rootPins[$identity]:-}
        if [[ -n $rootRevision && $rootRevision != $revision ]]; then
            print "drift: $nested pins $identity at $revision, the root pins it at $rootRevision"
            (( driftCount += 1 ))
        fi
    done
done

if (( driftCount > 0 )); then
    print "FAIL: $driftCount pin(s) of a nested package differ from the root. Set each one to the root revision, then run 'swift package resolve --package-path <package>'."
    exit $driftStatus
fi
print "OK: each nested pin of a root package has the root revision."

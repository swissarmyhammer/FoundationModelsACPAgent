#!/bin/zsh
# check-pin-drift.sh: find pin drift between the root package graph and the
# graphs of the nested packages, and align it on request.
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
# Each Package.resolved is gitignored (see .gitignore; the decision of the
# user: the family packages track `branch: main`, so the pins of a clone live
# only in its own files). Thus no commit can align the files of a clone, and
# this script does it in place. Run the check after `swift package resolve`
# and before each build or test of a nested package.
#
# A nested package resolves only in a checkout whose folder has the name
# `FoundationModelsACPAgent`: `.package(path: "..")` takes the name of the
# root package from its folder, and the nested manifests name that package.
#
# Usage: Scripts/check-pin-drift.sh [--align] [REPOSITORY]
#   --align     Rewrite each nested Package.resolved: each pin of a package
#               that the root also pins gets the state of the root pin (its
#               revision, and its branch or version). Then run
#               `swift package resolve --package-path <package>` for each
#               package that the script names, and run the check again.
#   REPOSITORY  The folder of the root package. The default is the parent
#               folder of this script.
#
# Exit status:
#   0  no drift, the root Package.resolved does not exist, or --align
#      rewrote the files.
#   1  a nested package pins a package of the root at a different revision.
#      The script writes one line for each such pin: the package, the root
#      revision and the nested revision.
#   2  a Package.resolved has no `pins` array that this script can read.
#   64 an argument that the script does not know (EX_USAGE of sysexits.h).

set -euo pipefail

# The nested packages that resolve their own graph. Each one depends on the
# root package by path (see their Package.swift files).
readonly nestedPackages=(IntegrationTests Benchmarks)

# The name of the lock file that SwiftPM writes at the root of each package.
readonly resolvedFileName=Package.resolved

# The exit status for drift, for a lock file that this script cannot read,
# and for a usage error (EX_USAGE of sysexits.h).
readonly driftStatus=1
readonly unreadableStatus=2
readonly usageStatus=64

# The macOS system jq. Using the full path keeps the result the same on each
# Mac, with or without a jq of a package manager on the PATH.
readonly jq=/usr/bin/jq

# The option that selects the align mode.
readonly alignOption=--align

mode=check
if [[ ${1:-} == $alignOption ]]; then
    mode=align
    shift
elif [[ ${1:-} == -* ]]; then
    print -u2 "error: unknown option $1. Usage: Scripts/check-pin-drift.sh [$alignOption] [REPOSITORY]"
    exit $usageStatus
fi
readonly mode
readonly repository=${1:-${0:A:h:h}}
readonly rootResolved=$repository/$resolvedFileName

# Writes one line `identity revision` for each pin of the lock file $1.
# Returns $unreadableStatus when the file has no `pins` array.
pinRevisions() {
    requirePins $1 || return
    $jq -r '.pins[] | "\(.identity) \(.state.revision)"' $1
}

# Returns $unreadableStatus, with a message, when the lock file $1 has no
# `pins` array.
requirePins() {
    if ! $jq -e '.pins | arrays' $1 >/dev/null 2>&1; then
        print -u2 "error: $1 has no pins array that this script can read"
        return $unreadableStatus
    fi
}

# Writes the drift of the nested lock file $2 (of the package $1) against the
# root pins, one line for each pin, and adds the count to driftCount.
reportDrift() {
    local nested=$1 nestedResolved=$2 nestedLines line identity revision rootRevision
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
}

# Rewrites the nested lock file $2 (of the package $1): each pin of a package
# that the root also pins gets the state of the root pin. It writes a
# temporary file beside the lock file, then moves it over the lock file, so a
# failure leaves the old file whole.
alignNested() {
    local nested=$1 nestedResolved=$2
    requirePins $nestedResolved || exit $unreadableStatus
    reportDrift $nested $nestedResolved
    $jq --slurpfile root $rootResolved '
        ($root[0].pins | map({key: .identity, value: .state}) | from_entries) as $rootStates
        | .pins |= map(if $rootStates[.identity] then .state = $rootStates[.identity] else . end)
    ' $nestedResolved > $nestedResolved.align
    mv $nestedResolved.align $nestedResolved
    print "aligned: $nestedResolved. Run 'swift package resolve --package-path $nested' from the root."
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
    if [[ $mode == align ]]; then
        alignNested $nested $nestedResolved
    else
        reportDrift $nested $nestedResolved
    fi
done

if [[ $mode == align ]]; then
    print "Then run Scripts/check-pin-drift.sh again: a resolve can add a pin that the root also pins."
    exit 0
fi
if (( driftCount > 0 )); then
    print "FAIL: $driftCount pin(s) of a nested package differ from the root. Run 'Scripts/check-pin-drift.sh $alignOption', then 'swift package resolve --package-path <package>', then this check again."
    exit $driftStatus
fi
print "OK: each nested pin of a root package has the root revision."

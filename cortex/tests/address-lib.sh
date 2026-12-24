# shellcheck shell=bash
# cortex/tests/address-lib.sh - names a test's temporary folder by an address
# a provenance record can hold.
#
# Usage: . cortex/tests/address-lib.sh
#        test_address_root <folder>
#          sets TEST_ADDRESS_ROOT to the folder by a name that holds no blank,
#          and TEST_ADDRESS_LINK to a folder the caller removes with its own,
#          or to nothing when there is none
#
# A provenance record names a repository by its address, and the record's
# reader, cortex/bin/cortex-provenance-lib.sh, refuses an address that holds a
# blank. A fixture that stands a local repository in for the original or for
# Cortex writes that repository's path into a record, and the temporary folder
# may lie under a path that holds a blank. This file owns the answer for every
# such fixture: the folder itself when its path holds no blank, and otherwise
# a link to it from a new folder under /tmp, whose path holds none. An address
# that names an existing folder is compared by the folder it leads to, so a
# home under a path with a blank is still what the scripts under test read.

# shellcheck disable=SC2034 # Both results are read by the test that sources this file.
test_address_root() {  # <folder>
  TEST_ADDRESS_ROOT=$1
  TEST_ADDRESS_LINK=
  case $1 in
    *[[:space:]]*) ;;
    *) return 0 ;;
  esac
  TEST_ADDRESS_LINK=$(mktemp -d /tmp/cortex-test-address.XXXXXX) || return 1
  ln -s "$1" "$TEST_ADDRESS_LINK/root" || return 1
  TEST_ADDRESS_ROOT=$TEST_ADDRESS_LINK/root
}

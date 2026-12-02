"""Info for the vite packages used"""

RULES_VITE_VERSION = "$Format:%(describe:tags=true)$"

# Vite versions with npm integrity hashes.
# Versions should be in descending order so TOOL_VERSIONS.keys()[0] is the latest.
TOOL_VERSIONS = {
    "6.3.5": {
        "npm": "sha512-cZn6NDFE7wdTpINgs++ZJ4N49W2vRp8LCKrn3Ob1kYNtOo21vfDoaV5GzBfLU4MovSAB8uNRm4jgzVQZ+mBzPQ==",
    },
    "6.0.0": {
        "npm": "sha512-Q2+5yQV79EdnpbNxjD3/QHVMCBaQ3Kpd4/uL51UGuh38bIIM+s4o3FqyCzRvTRwFb+cWIUeZvaWwS9y2LD2qeQ==",
    },
    "5.4.0": {
        "npm": "sha512-5xokfMX0PIiwCMCMb9ZJcMyh5wbBun0zUzKib+L65vAZ8GY9ePZMXxFrHbr/Kyll2+LSCY7xtERPpxkBDKngwg==",
    },
}

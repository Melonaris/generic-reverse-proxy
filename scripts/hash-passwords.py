#!/usr/bin/env python3
"""Create bcrypt hashes for several passwords at once (pmdb, budget, ...).

    python scripts/hash-passwords.py

Asks how many passwords you want, then each password twice (not shown while
typing). An empty password, one over 72 bytes (bcrypt ignores the rest), two
entries that differ, or a password you already entered is refused and asked
again (three tries each). Only when all are in does it print the hashes, one per
line, in single quotes for a .env file (the hashes contain $ characters).

The hashes are the same kind the apps' own "hash-password" command makes:
bcrypt, cost 10, prefix $2a$. Needs the bcrypt package: python -m pip install bcrypt

Without a terminal (piped stdin) it reads: the number on the first line, then
each password and its repeat on one line each. Any problem ends with exit code 1,
a message on stderr and nothing on stdout. Passwords are never printed or logged.
"""

import getpass
import sys

try:
    import bcrypt
except ImportError:
    sys.exit("The bcrypt package is missing. Install it with: python -m pip install bcrypt")

COST = 10
MAX_BYTES = 72
MAX_COUNT = 50
TRIES = 3


class Refused(Exception):
    pass


def main():
    interactive = sys.stdin.isatty()
    # piped input is UTF-8 (Windows would otherwise decode it with the old codepage)
    lines = None if interactive else iter(sys.stdin.buffer.read().decode("utf-8-sig").splitlines())

    def read(prompt, hidden=True):
        if interactive:
            return getpass.getpass(prompt) if hidden else input(prompt)
        line = next(lines, None)
        if line is None:
            raise Refused("Not enough lines. Expected: the number, then each password and its repeat on one line each.")
        return line

    def attempt(check):
        """Runs check() until it returns a value; a Refused is asked again on a terminal (TRIES times)."""
        for i in range(1, TRIES + 1):
            try:
                return check()
            except Refused as e:
                if not interactive:
                    raise
                if i == TRIES:
                    raise Refused(f"{e} Giving up after {TRIES} tries.")
                print(f"{e} Please try again.", file=sys.stderr)

    def ask_count():
        text = read("How many passwords? ", hidden=False).strip()
        if not text.isdigit() or not 1 <= int(text) <= MAX_COUNT:
            raise Refused(f"Enter a whole number from 1 to {MAX_COUNT}.")
        return int(text)

    try:
        count = attempt(ask_count)
        passwords = []
        for n in range(1, count + 1):
            def ask_password():
                first = read(f"Password {n} of {count}: ")
                second = read(f"Repeat password {n}: ")
                if not first.strip():
                    raise Refused(f"Password {n} must not be empty.")
                if len(first.encode("utf-8")) > MAX_BYTES:
                    raise Refused(f"Password {n} is too long: at most {MAX_BYTES} bytes.")
                if first != second:
                    raise Refused(f"The two entries of password {n} do not match.")
                if first in passwords:
                    raise Refused(f"Password {n} is the same as password {passwords.index(first) + 1}."
                                  " Every password must be different.")
                return first
            passwords.append(attempt(ask_password))
    except Refused as e:
        print(e, file=sys.stderr)
        return 1
    except (EOFError, KeyboardInterrupt):
        print("\nCancelled. Nothing was hashed.", file=sys.stderr)
        return 1

    if interactive:
        print(file=sys.stderr)
    for n, password in enumerate(passwords, 1):
        hashed = bcrypt.hashpw(password.encode("utf-8"), bcrypt.gensalt(COST)).decode("ascii")
        # $2a$ like the apps' own command; for these passwords bcrypt's $2a$ and $2b$ are the same hash
        print(f"{n}: '$2a${hashed[4:]}'")
    return 0


if __name__ == "__main__":
    sys.exit(main())

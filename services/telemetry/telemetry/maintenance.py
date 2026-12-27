"""Run retention before reporting and once an hour thereafter. Fail closed if maintenance stops."""

import time

from .settings import store_for


def main():
    store = store_for("maintenance")
    while True:
        try:
            store.maintain()
        except Exception:
            time.sleep(60)
        else:
            time.sleep(3600)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("Maintenance unavailable") from None

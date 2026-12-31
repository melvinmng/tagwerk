"""Count rows offline using only the verified production image. No intake or reporting role."""

import subprocess
import time

from standby import V1, guard, pilot, require


def check():
    guard()
    pilot.audit(V1)
    pilot.RUNTIME.mkdir(mode=0o700, exist_ok=True)
    require(pilot.secure(pilot.RUNTIME), "Unprotected runtime")
    require(not (pilot.RUNTIME / "opened").exists(), "Already in use")
    name = "tagwerk-empty-check"
    container = None
    try:
        pilot.unlock()
        container = pilot.output(
            "docker",
            "run",
            "-d",
            "--pull",
            "never",
            "--network",
            "none",
            "--read-only",
            "--name",
            name,
            "--user",
            "70:70",
            "--cap-drop",
            "ALL",
            "--log-driver",
            "none",
            "--tmpfs",
            "/tmp:rw,noexec,nosuid,nodev,size=8m",
            "--mount",
            f"type=bind,src={pilot.STORAGE}/pgdata,dst=/var/lib/postgresql/data",
            "--entrypoint",
            "postgres",
            f"tagwerk-telemetry-db:{V1}",
            "-D",
            "/var/lib/postgresql/data",
            "-k",
            "/tmp",
            "-c",
            "listen_addresses=",
            "-c",
            "default_transaction_read_only=on",
        )
        for _ in range(30):
            try:
                pilot.run(
                    "docker",
                    "exec",
                    container,
                    "pg_isready",
                    "-h",
                    "/tmp",
                    "-U",
                    "postgres",
                )
                break
            except subprocess.CalledProcessError:
                time.sleep(1)
        query = " UNION ALL ".join(
            "SELECT count(*) FROM metrics." + table
            for table in ("samples", "budget", "daily", "monthly")
        )
        counts = pilot.output(
            "docker",
            "exec",
            container,
            "psql",
            "-XAt",
            "-h",
            "/tmp",
            "-U",
            "postgres",
            "-d",
            "tagwerk",
            "-c",
            query,
        )
        require(
            counts.splitlines() == ["0"] * 4, "Expected an empty production database"
        )
        print("Production samples, budget, daily and monthly: 0, 0, 0, 0")
    finally:
        if container:
            pilot.run("docker", "stop", "-t", "30", container)
            pilot.run("docker", "rm", container)
        if (pilot.RUNTIME / "opened").exists():
            if pilot.STORAGE.is_mount():
                require(pilot.encrypted_store(), "Unexpected mount")
                pilot.run("umount", pilot.STORAGE)
            pilot.run("cryptsetup", "close", pilot.MAPPER)
            (pilot.RUNTIME / "opened").unlink()


if __name__ == "__main__":
    check()

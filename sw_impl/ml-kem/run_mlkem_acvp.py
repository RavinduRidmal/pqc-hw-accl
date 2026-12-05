#!/usr/bin/env python3
"""
ACVP Benchmark and Validation Runner for ML-KEM (PQClean).

Runs NIST ACVP test vectors against PQClean ML-KEM implementations (512, 768, 1024),
measures execution time in pure C (nanoseconds) without Python overhead, validates
results against ACVP expected outputs, filters duplicates, and exports all results
to a detailed CSV file.
"""

import argparse
import csv
import ctypes
import json
import os
import subprocess
import sys
from collections import defaultdict
from pathlib import Path


# Parameter set configurations
# (ek_bytes, dk_bytes, ct_bytes, ss_bytes)
CONFIGS = {
    "ML-KEM-512": {
        "ek_bytes": 800,
        "dk_bytes": 1632,
        "ct_bytes": 768,
        "ss_bytes": 32,
        "keygen_fn": "run_mlkem512_keygen",
        "enc_fn": "run_mlkem512_enc",
        "dec_fn": "run_mlkem512_dec",
    },
    "ML-KEM-768": {
        "ek_bytes": 1184,
        "dk_bytes": 2400,
        "ct_bytes": 1088,
        "ss_bytes": 32,
        "keygen_fn": "run_mlkem768_keygen",
        "enc_fn": "run_mlkem768_enc",
        "dec_fn": "run_mlkem768_dec",
    },
    "ML-KEM-1024": {
        "ek_bytes": 1568,
        "dk_bytes": 3168,
        "ct_bytes": 1568,
        "ss_bytes": 32,
        "keygen_fn": "run_mlkem1024_keygen",
        "enc_fn": "run_mlkem1024_enc",
        "dec_fn": "run_mlkem1024_dec",
    },
}

DEFAULT_FOLDERS = [
    "ML-KEM-keyGen-FIPS203",
    "ML-KEM-encapDecap-FIPS203",
    "ML-KEM-encapDecap-FIPS203-tr1",
]


def build_shared_library(base_dir: Path, so_path: Path):
    """Compiles libkem_runner.so if not already built."""
    if so_path.exists():
        return
    print(f"[*] Shared library {so_path.name} not found. Building with 'make'...")
    cmd = ["make", "-C", str(base_dir), so_path.name]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        print(f"[!] Build error:\n{res.stderr}")
        sys.exit(1)
    print("[*] Build succeeded.")


def load_c_library(so_path: Path):
    """Loads libkem_runner.so and configures ctypes function signatures."""
    lib = ctypes.CDLL(str(so_path.resolve()))

    for alg, cfg in CONFIGS.items():
        # KeyGen: (pk, sk, d, z, &time_ns)
        kg = getattr(lib, cfg["keygen_fn"])
        kg.argtypes = [
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.POINTER(ctypes.c_uint64),
        ]
        kg.restype = ctypes.c_int

        # Encap: (ct, ss, pk, m, &time_ns)
        enc = getattr(lib, cfg["enc_fn"])
        enc.argtypes = [
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.POINTER(ctypes.c_uint64),
        ]
        enc.restype = ctypes.c_int

        # Decap: (ss, ct, sk, &time_ns)
        dec = getattr(lib, cfg["dec_fn"])
        dec.argtypes = [
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.POINTER(ctypes.c_uint64),
        ]
        dec.restype = ctypes.c_int

    return lib


def load_acvp_data(folder_path: Path):
    """
    Loads test vectors for a given folder.
    Prefers internalProjection.json as it includes full test cases and expected values.
    Falls back to combining prompt.json and expectedResults.json.
    """
    proj_path = folder_path / "internalProjection.json"
    if proj_path.exists():
        with open(proj_path, "r", encoding="utf-8") as f:
            return json.load(f)

    prompt_path = folder_path / "prompt.json"
    expected_path = folder_path / "expectedResults.json"

    if prompt_path.exists() and expected_path.exists():
        with open(prompt_path, "r", encoding="utf-8") as f:
            prompt_data = json.load(f)
        with open(expected_path, "r", encoding="utf-8") as f:
            exp_data = json.load(f)

        # Merge expected results into prompt tests by (tgId, tcId)
        exp_lookup = {}
        for tg in exp_data.get("testGroups", []):
            tg_id = tg["tgId"]
            for t in tg.get("tests", []):
                exp_lookup[(tg_id, t["tcId"])] = t

        for tg in prompt_data.get("testGroups", []):
            tg_id = tg["tgId"]
            for t in tg.get("tests", []):
                exp = exp_lookup.get((tg_id, t["tcId"]), {})
                t.update(exp)

        return prompt_data

    raise FileNotFoundError(f"Neither internalProjection.json nor prompt/expectedResults found in {folder_path}")


def run_benchmarks(base_dir: Path, folders: list, output_csv: Path, verbose: bool = False):
    so_path = base_dir / "libkem_runner.so"
    build_shared_library(base_dir, so_path)
    lib = load_c_library(so_path)

    seen_tests = {}  # signature -> (folder, tgId, tcId)
    results = []
    stats = defaultdict(lambda: {"count": 0, "passed": 0, "failed": 0, "times_ns": []})
    duplicates_skipped = 0

    print("=" * 80)
    print("  ML-KEM ACVP Benchmark & Verification (PQClean)")
    print("=" * 80)

    for folder_name in folders:
        folder_path = base_dir / folder_name
        if not folder_path.exists():
            print(f"[!] Warning: Folder '{folder_name}' not found. Skipping.")
            continue

        try:
            data = load_acvp_data(folder_path)
        except Exception as e:
            print(f"[!] Error loading {folder_name}: {e}")
            continue

        revision = data.get("revision", "Unknown")
        mode = data.get("mode", "")
        test_groups = data.get("testGroups", [])

        print(f"\n[*] Processing '{folder_name}' (Revision: {revision}, Mode: {mode})")

        for tg in test_groups:
            tg_id = tg.get("tgId")
            param = tg.get("parameterSet")
            func = tg.get("function", tg.get("testType", "")).lower()
            test_type = tg.get("testType", "")

            if param not in CONFIGS:
                continue

            cfg = CONFIGS[param]

            # Map function to standard op: gen, enc, dec
            if "keygen" in mode.lower() or func == "aft" or "keygen" in func:
                op = "gen"
            elif "encapsulation" in func and "keycheck" not in func:
                op = "enc"
            elif "decapsulation" in func and "keycheck" not in func:
                op = "dec"
            else:
                # KeyCheck or other non-KEM API tests
                continue

            tests = tg.get("tests", [])
            tg_passed = 0
            tg_total = 0

            for t in tests:
                tc_id = t.get("tcId")

                # Build duplicate-detection input signature
                if op == "gen":
                    sig = (param, op, t.get("d", "").upper(), t.get("z", "").upper())
                elif op == "enc":
                    sig = (param, op, t.get("ek", "").upper(), t.get("m", "").upper())
                elif op == "dec":
                    sig = (param, op, t.get("dk", "").upper(), t.get("c", "").upper())
                else:
                    sig = None

                if sig in seen_tests:
                    prev_f, prev_tg, prev_tc = seen_tests[sig]
                    duplicates_skipped += 1
                    if verbose:
                        print(f"    [-] Skipping duplicate {op.upper()} in {param}: tcId {tc_id} matches {prev_f} tg {prev_tg} tc {prev_tc}")
                    continue

                seen_tests[sig] = (folder_name, tg_id, tc_id)
                tg_total += 1

                # Execute operation
                time_ns = ctypes.c_uint64(0)
                is_pass = False
                err_msg = ""

                if op == "gen":
                    d_bytes = bytes.fromhex(t["d"])
                    z_bytes = bytes.fromhex(t["z"])
                    pk_buf = ctypes.create_string_buffer(cfg["ek_bytes"])
                    sk_buf = ctypes.create_string_buffer(cfg["dk_bytes"])

                    fn = getattr(lib, cfg["keygen_fn"])
                    fn(pk_buf, sk_buf, d_bytes, z_bytes, ctypes.byref(time_ns))

                    gen_ek = pk_buf.raw.hex().upper()
                    gen_dk = sk_buf.raw.hex().upper()
                    exp_ek = t.get("ek", "").upper()
                    exp_dk = t.get("dk", "").upper()

                    if gen_ek == exp_ek and gen_dk == exp_dk:
                        is_pass = True
                    else:
                        err_msg = "Generated keypair did not match expected ek/dk"

                elif op == "enc":
                    ek_bytes = bytes.fromhex(t["ek"])
                    m_bytes = bytes.fromhex(t["m"])
                    ct_buf = ctypes.create_string_buffer(cfg["ct_bytes"])
                    ss_buf = ctypes.create_string_buffer(cfg["ss_bytes"])

                    fn = getattr(lib, cfg["enc_fn"])
                    fn(ct_buf, ss_buf, ek_bytes, m_bytes, ctypes.byref(time_ns))

                    gen_c = ct_buf.raw.hex().upper()
                    gen_k = ss_buf.raw.hex().upper()
                    exp_c = t.get("c", "").upper()
                    exp_k = t.get("k", "").upper()

                    if gen_c == exp_c and gen_k == exp_k:
                        is_pass = True
                    else:
                        err_msg = "Generated ciphertext/shared-secret did not match expected c/k"

                elif op == "dec":
                    dk_bytes = bytes.fromhex(t["dk"])
                    c_bytes = bytes.fromhex(t["c"])
                    ss_buf = ctypes.create_string_buffer(cfg["ss_bytes"])

                    fn = getattr(lib, cfg["dec_fn"])
                    fn(ss_buf, c_bytes, dk_bytes, ctypes.byref(time_ns))

                    gen_k = ss_buf.raw.hex().upper()
                    exp_k = t.get("k", "").upper()

                    if gen_k == exp_k:
                        is_pass = True
                    else:
                        err_msg = "Decapsulated shared-secret did not match expected k"

                # Record statistics
                t_ns = time_ns.value
                t_us = t_ns / 1000.0
                t_ms = t_ns / 1000000.0

                stat_key = (param, op)
                stats[stat_key]["count"] += 1
                if is_pass:
                    stats[stat_key]["passed"] += 1
                    tg_passed += 1
                else:
                    stats[stat_key]["failed"] += 1

                stats[stat_key]["times_ns"].append(t_ns)

                results.append({
                    "folder": folder_name,
                    "revision": revision,
                    "algorithm": param,
                    "operation": op,
                    "tg_id": tg_id,
                    "tc_id": tc_id,
                    "test_type": test_type,
                    "time_ns": t_ns,
                    "time_us": f"{t_us:.3f}",
                    "time_ms": f"{t_ms:.6f}",
                    "status": "PASS" if is_pass else "FAIL",
                    "error_message": err_msg,
                })

            status_str = f"PASS ({tg_passed}/{tg_total})" if tg_passed == tg_total else f"FAIL ({tg_passed}/{tg_total})"
            print(f"  -> TG {tg_id:2d} | {param:11s} | {op.upper():4s} | {tg_total:2d} tests | {status_str}")

    # Write CSV
    output_csv.parent.mkdir(parents=True, exist_ok=True)
    csv_headers = [
        "folder",
        "revision",
        "algorithm",
        "operation",
        "tg_id",
        "tc_id",
        "test_type",
        "time_ns",
        "time_us",
        "time_ms",
        "status",
        "error_message",
    ]
    with open(output_csv, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=csv_headers)
        writer.writeheader()
        writer.writerows(results)

    # Print summary table
    print("\n" + "=" * 80)
    print("  BENCHMARK & VERIFICATION SUMMARY")
    print("=" * 80)
    print(f"{'Algorithm':12s} | {'Op':4s} | {'Count':5s} | {'Passed':6s} | {'Failed':6s} | {'Min (µs)':9s} | {'Avg (µs)':9s} | {'Max (µs)':9s}")
    print("-" * 80)

    total_runs = sum(s["count"] for s in stats.values())
    total_passed = sum(s["passed"] for s in stats.values())
    total_failed = sum(s["failed"] for s in stats.values())

    for param in ["ML-KEM-512", "ML-KEM-768", "ML-KEM-1024"]:
        for op in ["gen", "enc", "dec"]:
            s = stats.get((param, op))
            if not s or s["count"] == 0:
                continue
            cnt = s["count"]
            pas = s["passed"]
            fai = s["failed"]
            times_us = [t / 1000.0 for t in s["times_ns"]]
            min_t = min(times_us)
            avg_t = sum(times_us) / len(times_us)
            max_t = max(times_us)
            print(f"{param:12s} | {op.upper():4s} | {cnt:5d} | {pas:6d} | {fai:6d} | {min_t:9.2f} | {avg_t:9.2f} | {max_t:9.2f}")

    print("-" * 80)
    print(f"Total Tests Executed: {total_runs} (Passed: {total_passed}, Failed: {total_failed})")
    print(f"Duplicates Skipped:   {duplicates_skipped}")
    print(f"Results saved to:     {output_csv.resolve()}")
    print("=" * 80 + "\n")

    return total_failed == 0


def main():
    parser = argparse.ArgumentParser(
        description="Benchmark and validate ML-KEM against NIST ACVP test vectors."
    )
    parser.add_argument(
        "--output", "-o",
        type=str,
        default="mlkem_acvp_results.csv",
        help="Destination CSV file path (default: mlkem_acvp_results.csv)",
    )
    parser.add_argument(
        "--folders", "-f",
        nargs="+",
        default=DEFAULT_FOLDERS,
        help="List of ACVP test folders to evaluate",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Enable detailed log output",
    )
    args = parser.parse_args()

    base_dir = Path(__file__).resolve().parent
    output_path = Path(args.output)
    if not output_path.is_absolute():
        output_path = base_dir / output_path

    success = run_benchmarks(
        base_dir=base_dir,
        folders=args.folders,
        output_csv=output_path,
        verbose=args.verbose,
    )
    sys.exit(0 if success else 1)


if __name__ == "__main__":
    main()

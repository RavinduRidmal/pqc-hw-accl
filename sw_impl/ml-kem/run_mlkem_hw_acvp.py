#!/usr/bin/env python3
"""
Hardware-Accelerated ACVP Benchmark & Validation Runner for ML-KEM.

Uses the Basys3 FPGA hardware accelerator (via ntt_fpga.py) over UART for all
polynomial NTT / INTT operations, while utilizing the unmodified algorithms
from PQClean for sampling, hashing, symmetric primitives, and encoding.

Benchmarks and validates ML-KEM-512, ML-KEM-768, and ML-KEM-1024 operations
(key generation, encapsulation, decapsulation) against NIST ACVP test vectors.
"""

import argparse
import csv
import ctypes
import glob
import json
import os
import subprocess
import sys
import time
from collections import defaultdict
from pathlib import Path

# Ensure pyserial can be imported if installed in ~/.local
LOCAL_SITE = Path("/home/ravindu/.local/lib/python3.14/site-packages")
if LOCAL_SITE.exists() and str(LOCAL_SITE) not in sys.path:
    sys.path.append(str(LOCAL_SITE))

from ntt_fpga import NttFpga, SimulatedBoard, FpgaError


CONFIGS = {
    "ML-KEM-512": {
        "k": 2,
        "ek_bytes": 800,
        "dk_bytes": 1632,
        "ct_bytes": 768,
        "ss_bytes": 32,
        "keygen_fn": "run_mlkem512_keygen",
        "enc_fn": "run_mlkem512_enc",
        "dec_fn": "run_mlkem512_dec",
    },
    "ML-KEM-768": {
        "k": 3,
        "ek_bytes": 1184,
        "dk_bytes": 2400,
        "ct_bytes": 1088,
        "ss_bytes": 32,
        "keygen_fn": "run_mlkem768_keygen",
        "enc_fn": "run_mlkem768_enc",
        "dec_fn": "run_mlkem768_dec",
    },
    "ML-KEM-1024": {
        "k": 4,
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

MONT = 2285  # Montgomery factor R mod 3329 (2^16 mod 3329)


def build_hw_shared_library(base_dir: Path, so_path: Path):
    """Compiles libkem_runner_hw.so if needed."""
    if so_path.exists():
        return
    print(f"[*] Building hardware runner shared library {so_path.name}...")
    cmd = ["make", "-C", str(base_dir), so_path.name]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        print(f"[!] Build error:\n{res.stderr}")
        sys.exit(1)
    print("[*] Build complete.")


def load_acvp_data(folder_path: Path):
    """Loads ACVP test vectors, preferring internalProjection.json."""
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

        exp_lookup = {}
        for tg in exp_data.get("testGroups", []):
            tg_id = tg["tgId"]
            for t in tg.get("tests", []):
                exp_lookup[(tg_id, t["tcId"])] = t

        for tg in prompt_data.get("testGroups", []):
            tg_id = tg["tgId"]
            for t in tg.get("tests", []):
                t.update(exp_lookup.get((tg_id, t["tcId"]), {}))
        return prompt_data

    raise FileNotFoundError(f"No ACVP json files found in {folder_path}")


def find_serial_port():
    """Locates connected USB serial port for FPGA."""
    ports = glob.glob("/dev/ttyUSB*") + glob.glob("/dev/ttyACM*")
    return ports[0] if ports else None


def run_hw_benchmarks(
    base_dir: Path,
    folders: list,
    output_csv: Path,
    port: str = None,
    baud: int = 115200,
    sim_mode: bool = False,
    limit_per_group: int = None,
    verbose: bool = False,
):
    so_path = base_dir / "libkem_runner_hw.so"
    build_hw_shared_library(base_dir, so_path)
    lib = ctypes.CDLL(str(so_path.resolve()))

    # Configure KEM C function signatures
    for alg, cfg in CONFIGS.items():
        for fn_name in [cfg["keygen_fn"], cfg["enc_fn"], cfg["dec_fn"]]:
            fn = getattr(lib, fn_name)
            if "keygen" in fn_name:
                fn.argtypes = [
                    ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p,
                    ctypes.POINTER(ctypes.c_uint64)
                ]
            elif "enc" in fn_name:
                fn.argtypes = [
                    ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p,
                    ctypes.POINTER(ctypes.c_uint64)
                ]
            else:
                fn.argtypes = [
                    ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p,
                    ctypes.POINTER(ctypes.c_uint64)
                ]
            fn.restype = ctypes.c_int

    # Initialize FPGA connection
    if sim_mode:
        print("[*] Running in SIMULATION mode (SimulatedBoard model)")
        fpga = NttFpga(ser=SimulatedBoard())
    else:
        if port is None:
            port = find_serial_port()
            if port is None:
                print("[!] No /dev/ttyUSB serial device detected.")
                print("    Falling back to simulated FPGA board (--sim).")
                fpga = NttFpga(ser=SimulatedBoard())
                sim_mode = True
            else:
                print(f"[*] Auto-detected FPGA serial port: {port}")
        if not sim_mode:
            try:
                print(f"[*] Connecting to FPGA accelerator on {port} @ {baud} baud...")
                fpga = NttFpga(port, baud=baud)
                if not fpga.ping():
                    raise FpgaError("Ping failed after connect")
                print("[*] FPGA hardware accelerator ready and ping acknowledged (ACK 0x06).")
            except Exception as e:
                print(f"[!] Could not connect to FPGA on {port}: {e}")
                print("    Falling back to simulated board model.")
                fpga = NttFpga(ser=SimulatedBoard())
                sim_mode = True

    # Track transform statistics
    metrics = {
        "current_ntt": 0,
        "current_intt": 0,
        "current_hw_sec": 0.0,
    }

    # Define ctypes hook callback
    HOOK_TYPE = ctypes.CFUNCTYPE(None, ctypes.POINTER(ctypes.c_int16), ctypes.c_int, ctypes.c_int)

    @HOOK_TYPE
    def ntt_hook_callback(r_ptr, is_inv, k):
        r = [r_ptr[i] for i in range(256)]
        r_reduced = [(x % 3329 + 3329) % 3329 for x in r]

        t0 = time.perf_counter()
        if is_inv == 0:
            metrics["current_ntt"] += 1
            res = fpga.ntt(r_reduced)
            metrics["current_hw_sec"] += time.perf_counter() - t0
            for i in range(256):
                r_ptr[i] = res[i]
        else:
            metrics["current_intt"] += 1
            res = fpga.intt(r_reduced)
            metrics["current_hw_sec"] += time.perf_counter() - t0
            # Apply Montgomery scaling factor for PQClean caller
            for i in range(256):
                r_ptr[i] = (res[i] * MONT) % 3329

    # Set hook in C shared library
    lib.set_fpga_ntt_hook.argtypes = [HOOK_TYPE]
    lib.set_fpga_ntt_hook(ntt_hook_callback)

    seen_tests = {}
    results = []
    stats = defaultdict(lambda: {
        "count": 0, "passed": 0, "failed": 0,
        "times_ns": [], "hw_times_ms": [],
        "ntt_counts": [], "intt_counts": []
    })
    duplicates_skipped = 0

    target_str = "FPGA Hardware Accelerator (/dev/ttyUSB1)" if not sim_mode else "Simulated FPGA Board"
    print("=" * 85)
    print(f"  ML-KEM Hardware-Accelerated Benchmark & ACVP Validation")
    print(f"  Target: {target_str}")
    print("=" * 85)

    for folder_name in folders:
        folder_path = base_dir / folder_name
        if not folder_path.exists():
            continue

        data = load_acvp_data(folder_path)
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

            if "keygen" in mode.lower() or func == "aft" or "keygen" in func:
                op = "gen"
            elif "encapsulation" in func and "keycheck" not in func:
                op = "enc"
            elif "decapsulation" in func and "keycheck" not in func:
                op = "dec"
            else:
                continue

            tests = tg.get("tests", [])
            if limit_per_group and limit_per_group > 0:
                tests = tests[:limit_per_group]

            tg_passed = 0
            tg_total = 0

            for t in tests:
                tc_id = t.get("tcId")

                if op == "gen":
                    sig = (param, op, t.get("d", "").upper(), t.get("z", "").upper())
                elif op == "enc":
                    sig = (param, op, t.get("ek", "").upper(), t.get("m", "").upper())
                elif op == "dec":
                    sig = (param, op, t.get("dk", "").upper(), t.get("c", "").upper())
                else:
                    sig = None

                if sig in seen_tests:
                    duplicates_skipped += 1
                    continue

                seen_tests[sig] = (folder_name, tg_id, tc_id)
                tg_total += 1

                # Reset per-op transform metrics
                metrics["current_ntt"] = 0
                metrics["current_intt"] = 0
                metrics["current_hw_sec"] = 0.0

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
                    is_pass = (gen_ek == exp_ek and gen_dk == exp_dk)
                    if not is_pass:
                        err_msg = "Keypair mismatch"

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
                    is_pass = (gen_c == exp_c and gen_k == exp_k)
                    if not is_pass:
                        err_msg = "Ciphertext/secret mismatch"

                elif op == "dec":
                    dk_bytes = bytes.fromhex(t["dk"])
                    c_bytes = bytes.fromhex(t["c"])
                    ss_buf = ctypes.create_string_buffer(cfg["ss_bytes"])

                    fn = getattr(lib, cfg["dec_fn"])
                    fn(ss_buf, c_bytes, dk_bytes, ctypes.byref(time_ns))

                    gen_k = ss_buf.raw.hex().upper()
                    exp_k = t.get("k", "").upper()
                    is_pass = (gen_k == exp_k)
                    if not is_pass:
                        err_msg = "Decapsulation secret mismatch"

                t_ns = time_ns.value
                t_us = t_ns / 1000.0
                t_ms = t_ns / 1000000.0
                hw_ms = metrics["current_hw_sec"] * 1000.0
                n_ntt = metrics["current_ntt"]
                n_intt = metrics["current_intt"]

                stat_key = (param, op)
                stats[stat_key]["count"] += 1
                if is_pass:
                    stats[stat_key]["passed"] += 1
                    tg_passed += 1
                else:
                    stats[stat_key]["failed"] += 1

                stats[stat_key]["times_ns"].append(t_ns)
                stats[stat_key]["hw_times_ms"].append(hw_ms)
                stats[stat_key]["ntt_counts"].append(n_ntt)
                stats[stat_key]["intt_counts"].append(n_intt)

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
                    "hw_time_ms": f"{hw_ms:.3f}",
                    "ntt_count": n_ntt,
                    "intt_count": n_intt,
                    "status": "PASS" if is_pass else "FAIL",
                    "error_message": err_msg,
                })

                if verbose:
                    print(f"    [tc {tc_id:3d}] {op.upper()} {t_ms:7.2f}ms (HW: {hw_ms:7.2f}ms, {n_ntt} NTT, {n_intt} INTT) -> {'PASS' if is_pass else 'FAIL'}")

            status_str = f"PASS ({tg_passed}/{tg_total})" if tg_passed == tg_total else f"FAIL ({tg_passed}/{tg_total})"
            avg_ms = (sum(stats[(param, op)]["times_ns"][-tg_total:]) / tg_total / 1e6) if tg_total > 0 else 0
            print(f"  -> TG {tg_id:2d} | {param:11s} | {op.upper():4s} | {tg_total:2d} tests | {status_str} | Avg: {avg_ms:6.2f} ms")

    # Export to CSV
    output_csv.parent.mkdir(parents=True, exist_ok=True)
    fieldnames = [
        "folder", "revision", "algorithm", "operation",
        "tg_id", "tc_id", "test_type",
        "time_ns", "time_us", "time_ms", "hw_time_ms",
        "ntt_count", "intt_count",
        "status", "error_message"
    ]
    with open(output_csv, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(results)

    # Print summary table
    print("\n" + "=" * 95)
    print("  HARDWARE-ACCELERATED BENCHMARK SUMMARY")
    print("=" * 95)
    print(f"{'Algorithm':12s} | {'Op':4s} | {'Count':5s} | {'Passed':6s} | {'Failed':6s} | {'Transforms':10s} | {'Min (ms)':9s} | {'Avg (ms)':9s} | {'Max (ms)':9s}")
    print("-" * 95)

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
            times_ms = [t / 1e6 for t in s["times_ns"]]
            avg_ntt = sum(s["ntt_counts"]) // cnt
            avg_intt = sum(s["intt_counts"]) // cnt
            tf_str = f"{avg_ntt}N + {avg_intt}I"
            min_t = min(times_ms)
            avg_t = sum(times_ms) / len(times_ms)
            max_t = max(times_ms)
            print(f"{param:12s} | {op.upper():4s} | {cnt:5d} | {pas:6d} | {fai:6d} | {tf_str:10s} | {min_t:9.2f} | {avg_t:9.2f} | {max_t:9.2f}")

    print("-" * 95)
    print(f"Total Tests Executed: {total_runs} (Passed: {total_passed}, Failed: {total_failed})")
    print(f"Duplicates Skipped:   {duplicates_skipped}")
    print(f"Results saved to:     {output_csv.resolve()}")
    print("=" * 95 + "\n")

    return total_failed == 0


def main():
    parser = argparse.ArgumentParser(
        description="Benchmark and validate ML-KEM using Basys3 NTT FPGA accelerator."
    )
    parser.add_argument(
        "--port", "-p",
        type=str,
        default="/dev/ttyUSB1",
        help="UART serial port connected to FPGA (default: /dev/ttyUSB1)",
    )
    parser.add_argument(
        "--baud", "-b",
        type=int,
        default=115200,
        help="UART baud rate (default: 115200)",
    )
    parser.add_argument(
        "--sim",
        action="store_true",
        help="Run using simulated FPGA board model instead of physical hardware",
    )
    parser.add_argument(
        "--limit", "-l",
        type=int,
        default=None,
        help="Optional limit on number of tests per group (useful for quick board checks)",
    )
    parser.add_argument(
        "--output", "-o",
        type=str,
        default="mlkem_hw_acvp_results.csv",
        help="Destination CSV file path (default: mlkem_hw_acvp_results.csv)",
    )
    parser.add_argument(
        "--folders", "-f",
        nargs="+",
        default=DEFAULT_FOLDERS,
        help="List of ACVP test directories to evaluate",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Print per-test execution details",
    )
    args = parser.parse_args()

    base_dir = Path(__file__).resolve().parent
    output_path = Path(args.output)
    if not output_path.is_absolute():
        output_path = base_dir / output_path

    success = run_hw_benchmarks(
        base_dir=base_dir,
        folders=args.folders,
        output_csv=output_path,
        port=args.port,
        baud=args.baud,
        sim_mode=args.sim,
        limit_per_group=args.limit,
        verbose=args.verbose,
    )
    sys.exit(0 if success else 1)


if __name__ == "__main__":
    main()

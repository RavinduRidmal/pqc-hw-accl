# Contents

## `/hardware_impl`

Contains the Vivado project for the NTT hardware accelerator. Vivado manages the project files.

The design files are located in `hardware_impl/ntt-core/ntt-core.srcs/`:

* `sources_1/` – Hardware design source files.
* `constrs_1/` – FPGA pin assignments and timing constraints.
* `sim_1/` – Simulation testbenches and related files.

## `/sw_impl`

Contains the software implementations and scripts used to test and verify the hardware accelerator.

### `/sw_impl/fips_algo`

Contains Python implementations of the FIPS 203 NTT and inverse NTT algorithms in `NTT.py`.

### `/sw_impl/ml-kem`

Contains the C implementations of ML-KEM-512, ML-KEM-768, and ML-KEM-1024, obtained from the PQClean repository.

* `common/` – Shared source files and utilities.
* `crypto_kem/` – ML-KEM implementations for the supported security levels.
* `ntt_fpga.py` – Python driver and API for communicating with the hardware accelerator via the `pyserial` library.
* `ntt_hook.c` and `ntt_hook.h` – C interface for integrating the hardware accelerator with the ML-KEM software.
* `ntt_hw.c`, `ntt_hw_512.c`, `ntt_hw_768.c`, and `ntt_hw_1024.c` – Hardware integration code for the NTT operations, including support for the three ML-KEM parameter sets.
* `kem_runner.c` – C runner used to execute the ML-KEM implementation.
* `Makefile` – Build configuration for compiling the software and generating the required libraries.
* `libkem_runner.so` and `libkem_runner_hw.so` – Shared libraries for software-only and hardware-accelerated execution, respectively.

### NIST ACVP test vectors

The following directories contain test vectors from the NIST Automated Cryptographic Validation Protocol (ACVP) for testing ML-KEM:

* `ML-KEM-keyGen-FIPS203/` – Key generation test vectors.
* `ML-KEM-encapDecap-FIPS203/` – Encapsulation and decapsulation test vectors.
* `ML-KEM-encapDecap-FIPS203-tr1/` – Additional encapsulation and decapsulation test vectors.

### Test and evaluation scripts

* `run_mlkem_acvp.py` – Runs the software-only ML-KEM implementation using the ACVP test vectors and measures execution time and correctness.
* `run_mlkem_hw_acvp.py` – Runs the hardware-accelerated ML-KEM implementation using the ACVP test vectors and measures execution time and correctness.

The results are saved in `mlkem_acvp_results.csv` for software-only execution and `mlkem_hw_acvp_results.csv` for hardware-accelerated execution.

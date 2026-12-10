from pathlib import Path
import shutil


ROOT = Path(__file__).resolve().parent

GENERATED_DIRECTORIES = (
    "db",
    "incremental_db",
    "output_files",
    "simulation/modelsim/rtl_work",
)

GENERATED_FILES = (
    "fft_nativelink_simulation.rpt",
    "rom/twiddle.vectors",
    "rom/twiddle_hex.txt",
    "rom/twiddle_hex_formatted.txt",
    "simulation/modelsim/vsim.wlf",
    "simulation/modelsim/msim_transcript",
    "simulation/modelsim/modelsim.ini",
    "simulation/modelsim/fft_run_msim_rtl_verilog.do.bak",
    "simulation/modelsim/rom/twiddle.vectors",
    "simulation/modelsim/rom/test_in.memh",
    "simulation/modelsim/rom/gt_test_out.memh",
    "simulation/modelsim/rom/test_out.memh",
    "simulation/modelsim/rom/test_out.mem",
    "test_case.pdf",
)


def main():
    for relative_path in GENERATED_DIRECTORIES:
        path = ROOT / relative_path
        if path.is_dir():
            shutil.rmtree(path)
            print(f"Removed directory: {relative_path}")

    for relative_path in GENERATED_FILES:
        path = ROOT / relative_path
        if path.is_file():
            path.unlink()
            print(f"Removed file: {relative_path}")


if __name__ == "__main__":
    main()

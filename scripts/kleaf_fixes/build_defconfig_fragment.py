"""Generate a Kleaf fragment from the original and configured GKI defconfigs."""

import argparse
import re
from pathlib import Path


CONFIG_LINE = re.compile(
    r"(CONFIG_[A-Za-z0-9_]+)=.*|# (CONFIG_[A-Za-z0-9_]+) is not set(?:[ \t]+#.*)?"
)
DISABLED_VALUE = re.compile(r"^(CONFIG_[A-Za-z0-9_]+)=n(?=$|[ \t]+#)")


def read_options(path: Path) -> dict[str, list[str]]:
    options: dict[str, list[str]] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        match = CONFIG_LINE.fullmatch(line)
        if match is None:
            continue
        name = match.group(1) or match.group(2)
        # Keep repeated assignments and order each symbol by its final occurrence.
        previous = options.pop(name, [])
        previous.append(line)
        options[name] = previous
    return options


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("configured", type=Path)
    parser.add_argument("fragment", type=Path)
    args = parser.parse_args()

    baseline = read_options(args.baseline)
    configured = read_options(args.configured)
    fragment = []
    for name, assignments in configured.items():
        # An appended assignment can reassert the base value after other
        # Kleaf fragments have changed it, so compare the full assignment list.
        if assignments != baseline.get(name):
            fragment.append(DISABLED_VALUE.sub(r"# \1 is not set", assignments[-1]))

    args.fragment.write_text("".join(f"{line}\n" for line in fragment), encoding="utf-8")
    print(f"原始 defconfig 保留 {len(baseline)} 个配置项，fragment 覆盖 {len(fragment)} 个配置项")
    for name in sorted(baseline.keys() - configured.keys()):
        print(f"::notice::{name} 在修改后的 defconfig 中缺失，保留原始设置")


if __name__ == "__main__":
    main()

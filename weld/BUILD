# Weld package for the Blood adapter rules (`//weld:defs.bzl`, `//weld:toolchain.bzl`, `//weld:pkgs.bzl`).

load(":toolchain.bzl", "blood_toolchain_download")

# Default internal Blood toolchain (`@rules_blood//weld:blood`), downloaded lazily for the host machine.
# Downstream repos inherit this automatically unless they set `config = {"blood": {"toolchain": ...}}` in `WELD`.
blood_toolchain_download(
    name = "blood",
    visibility = ["PUBLIC"],
)

filegroup(
    name = "rules",
    srcs = glob(["*.bzl"]),
    visibility = ["PUBLIC"],
)

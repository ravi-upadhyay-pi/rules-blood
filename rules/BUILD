# Weld package for the Blood adapter rules (`//rules:defs.bzl`, `//rules:toolchain.bzl`, `//rules:pkgs.bzl`).

load(":toolchain.bzl", "blood_toolchain_download")

# Default internal Blood toolchain (`@rules_blood//rules:blood`), downloaded lazily for the host machine.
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

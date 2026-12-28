export_file(
    name = "LICENSE",
    visibility = ["PUBLIC"],
)

export_file(
    name = "README.md",
    visibility = ["PUBLIC"],
)

filegroup(
    name = "bazel_rules",
    srcs = glob(["bazel/*.bzl"]),
    visibility = ["//tests:"],
)

## Required

- [Home \| mise\-en\-place](https://mise.jdx.dev/)

## Setup every installed runtime

Without `-r`, the script checks Homebrew and sets up every supported runtime whose formula is installed (`mise`).

```bash
./runtime/setup.sh
```

## Setup mise

1. Execute runtime setup script with the runtime option set to mise.

```bash
./runtime/setup.sh -r mise
```

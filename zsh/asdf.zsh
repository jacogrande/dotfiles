# asdf version manager (binary in ~/.local/bin); shims shadow system tools
export ASDF_DATA_DIR="$HOME/.asdf"
export PATH="$ASDF_DATA_DIR/shims:$PATH"
# Resolve partial versions in .nvmrc ("24") to the newest installed match
export ASDF_NODEJS_LEGACY_FILE_DYNAMIC_STRATEGY=latest_installed

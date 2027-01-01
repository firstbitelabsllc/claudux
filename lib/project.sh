#!/bin/bash
# Project detection and configuration utilities

# Emit a warning through warn() if loaded, else stderr.
_project_config_warn() {
    if declare -F warn >/dev/null 2>&1 || command -v warn &> /dev/null; then
        warn "$1"
    else
        echo "warning: $1" >&2
    fi
}

# Extract a string value for KEY from FILE without jq.
# Usage: json_string_value_no_jq <key> <file> [section]
# Defaults section to "project" (matching claudux.json). Pass "" for flat files
# like .claudux.json. Uses Node.js JSON.parse when available so minified JSON,
# nested objects, and unrelated sibling sections never collide; exits 2 if the
# file contains invalid JSON.
json_string_value_no_jq() {
    local key="$1" file="$2" section="${3-project}" value=""

    if command -v node >/dev/null 2>&1; then
        node -e '
const fs = require("node:fs");
const [file, section, key] = process.argv.slice(1);
let data;
try {
  data = JSON.parse(fs.readFileSync(file, "utf8"));
} catch {
  process.exit(2);
}
if (!data || typeof data !== "object" || Array.isArray(data)) {
  process.exit(0);
}
const container = section
  ? (data[section] && typeof data[section] === "object" && !Array.isArray(data[section]) ? data[section] : null)
  : data;
if (container && typeof container[key] === "string") {
  process.stdout.write(container[key]);
}
' "$file" "$section" "$key" 2>/dev/null
        return $?
    fi

    if [[ -n "$section" ]]; then
        value=$(awk -v sec="\"$section\"[[:space:]]*:" -v pat="\"$key\"[[:space:]]*:" '
            $0 ~ sec { insec = 1; depth = 0 }
            insec {
                line = $0
                if (depth == 1 && line ~ pat) { print line; exit }
                opens = gsub(/\{/, "{", line)
                closes = gsub(/\}/, "}", line)
                depth += opens - closes
                if (depth <= 0) { exit }
            }
        ' "$file" 2>/dev/null | sed -n "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1)
    else
        value=$(sed -n "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$file" 2>/dev/null | head -1)
    fi

    printf '%s' "$value"
}

# Load project configuration from claudux.json or .claudux.json
load_project_config() {
    PROJECT_NAME="Your Project"
    PROJECT_TYPE="generic"
    PROJECT_MODEL=""

    local parsed="" rc=0

    # Try claudux.json first
    if [[ -f "claudux.json" ]]; then
        if command -v jq &> /dev/null; then
            if ! jq -e . claudux.json >/dev/null 2>&1; then
                _project_config_warn "Invalid JSON in claudux.json; falling back to defaults."
            else
                parsed=$(jq -r 'if (.project | type) == "object" and (.project.name | type) == "string" then .project.name else empty end' claudux.json 2>/dev/null || echo "")
                if [[ -n "$parsed" ]]; then PROJECT_NAME="$parsed"; fi
                parsed=$(jq -r 'if (.project | type) == "object" and (.project.type | type) == "string" then .project.type else empty end' claudux.json 2>/dev/null || echo "")
                if [[ -n "$parsed" ]]; then PROJECT_TYPE="$parsed"; fi
                parsed=$(jq -r 'if (.project | type) == "object" and (.project.model | type) == "string" then .project.model else empty end' claudux.json 2>/dev/null || echo "")
                if [[ -n "$parsed" ]]; then PROJECT_MODEL="$parsed"; fi
            fi
        else
            # jq is optional, so parse the scalars we need via Node.js (or awk fallback).
            parsed=$(json_string_value_no_jq "name" claudux.json "project") || rc=$?
            if [[ $rc -eq 2 ]]; then
                _project_config_warn "Invalid JSON in claudux.json; falling back to defaults."
            else
                if [[ -n "$parsed" ]]; then PROJECT_NAME="$parsed"; fi
                parsed=$(json_string_value_no_jq "type" claudux.json "project") || true
                if [[ -n "$parsed" ]]; then PROJECT_TYPE="$parsed"; fi
                parsed=$(json_string_value_no_jq "model" claudux.json "project") || true
                if [[ -n "$parsed" ]]; then PROJECT_MODEL="$parsed"; fi
            fi
        fi
    # Fallback to .claudux.json
    elif [[ -f ".claudux.json" ]]; then
        if command -v jq &> /dev/null; then
            if ! jq -e . .claudux.json >/dev/null 2>&1; then
                _project_config_warn "Invalid JSON in .claudux.json; falling back to defaults."
            else
                parsed=$(jq -r 'if (type == "object") and (.name | type) == "string" then .name else empty end' .claudux.json 2>/dev/null || echo "")
                if [[ -n "$parsed" ]]; then PROJECT_NAME="$parsed"; fi
                parsed=$(jq -r 'if (type == "object") and (.type | type) == "string" then .type else empty end' .claudux.json 2>/dev/null || echo "")
                if [[ -n "$parsed" ]]; then PROJECT_TYPE="$parsed"; fi
                parsed=$(jq -r 'if (type == "object") and (.model | type) == "string" then .model else empty end' .claudux.json 2>/dev/null || echo "")
                if [[ -n "$parsed" ]]; then PROJECT_MODEL="$parsed"; fi
            fi
        else
            parsed=$(json_string_value_no_jq "name" .claudux.json "") || rc=$?
            if [[ $rc -eq 2 ]]; then
                _project_config_warn "Invalid JSON in .claudux.json; falling back to defaults."
            else
                if [[ -n "$parsed" ]]; then PROJECT_NAME="$parsed"; fi
                parsed=$(json_string_value_no_jq "type" .claudux.json "") || true
                if [[ -n "$parsed" ]]; then PROJECT_TYPE="$parsed"; fi
                parsed=$(json_string_value_no_jq "model" .claudux.json "") || true
                if [[ -n "$parsed" ]]; then PROJECT_MODEL="$parsed"; fi
            fi
        fi
    fi
    
    # A configured type must be one the detector/templates understand; an
    # unknown value (e.g. "node") would otherwise silently suppress
    # auto-detection AND degrade to the generic profile. Template-backed types
    # (flutter, android, rails, ...) are valid too — build_generation_prompt
    # loads lib/templates/${PROJECT_TYPE}-project-config.json for them.
    case "$PROJECT_TYPE" in
        ios|nextjs|react|nodejs|javascript|rust|python|go|java|generic|"") ;;
        *)
            if [[ -n "${LIB_DIR:-}" ]] && [[ -f "$LIB_DIR/templates/${PROJECT_TYPE}-project-config.json" ]]; then
                : # template-backed type — accept as configured
            else
                if declare -F warn >/dev/null 2>&1 || command -v warn &> /dev/null; then
                    warn "Unknown project.type '$PROJECT_TYPE' in config; valid: ios, nextjs, react, nodejs, javascript, rust, python, go, java, generic, or any type with a lib/templates/<type>-project-config.json. Falling back to auto-detection."
                else
                    echo "⚠️  Unknown project.type '$PROJECT_TYPE'; falling back to auto-detection." >&2
                fi
                PROJECT_TYPE="generic"
            fi
            ;;
    esac

    # Auto-detect type if not specified
    if [[ -z "$PROJECT_TYPE" ]] || [[ "$PROJECT_TYPE" == "generic" ]]; then
        PROJECT_TYPE=$(detect_project_type)
    fi
    
    export PROJECT_NAME
    export PROJECT_TYPE
    # consumed by claude-utils.sh / cleanup.sh when FORCE_MODEL is unset
    export PROJECT_MODEL
}

# Detect project type from file patterns
detect_project_type() {
    # iOS/Swift project
    if [[ -f "Project.swift" ]] || [[ -n "$(find . -maxdepth 1 -name "*.xcodeproj" -o -name "*.xcworkspace" 2>/dev/null | head -1)" ]]; then
        echo "ios"
    # Next.js project (check before React)
    elif [[ -f "next.config.js" ]] || [[ -f "next.config.mjs" ]] || [[ -f "next.config.ts" ]] || ([[ -f "package.json" ]] && grep -q '"next"' package.json 2>/dev/null); then
        echo "nextjs"
    # React project
    elif [[ -f "package.json" ]] && grep -q '"react"' package.json 2>/dev/null; then
        echo "react"
    # Node.js project
    elif [[ -f "package.json" ]] && grep -q '"@types/node"' package.json 2>/dev/null; then
        echo "nodejs"
    # JavaScript project
    elif [[ -f "package.json" ]]; then
        echo "javascript"
    # Rust project
    elif [[ -f "Cargo.toml" ]]; then
        echo "rust"
    # Python project
    elif [[ -f "pyproject.toml" ]] || [[ -f "setup.py" ]] || [[ -f "requirements.txt" ]]; then
        echo "python"
    # Go project
    elif [[ -f "go.mod" ]]; then
        echo "go"
    # Java project
    elif [[ -f "pom.xml" ]] || [[ -f "build.gradle" ]] || [[ -f "build.gradle.kts" ]]; then
        echo "java"
    else
        echo "generic"
    fi
}

# Find project logo/icon
find_project_logo() {
    local logo_path=""
    
    # iOS app icon
    if [[ "$PROJECT_TYPE" == "ios" ]]; then
        # Look for app icon in Assets
        logo_path=$(find . -path "*/Assets.xcassets/AppIcon.appiconset/*.png" -o -path "*/Assets.xcassets/AppIcon.appiconset/*.jpg" 2>/dev/null | grep -E "(1024|512)" | head -1)
        
        # Try other common locations
        if [[ -z "$logo_path" ]]; then
            logo_path=$(find . -name "logo*.png" -o -name "logo*.jpg" -o -name "icon*.png" -o -name "icon*.jpg" 2>/dev/null | grep -v node_modules | head -1)
        fi
    else
        # Generic logo search
        logo_path=$(find . -maxdepth 3 -name "logo*.png" -o -name "logo*.jpg" -o -name "logo*.svg" -o -name "icon*.png" -o -name "icon*.svg" 2>/dev/null | grep -v node_modules | head -1)
    fi
    
    echo "$logo_path"
}

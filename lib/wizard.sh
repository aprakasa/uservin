#!/bin/bash
#
# lib/wizard.sh - Interactive configuration wizard
#

# Global configuration variables (set by run_wizard)
CONFIG_HOSTNAME=""
CONFIG_TIMEZONE=""
CONFIG_USERNAME=""
CONFIG_SSH_PORT=""
CONFIG_SSH_KEY=""
CONFIG_ENABLE_AUTO_UPDATES=""
CONFIG_ENABLE_SWAP=""
CONFIG_ENABLE_ZRAM=""
CONFIG_ENABLE_MLKEM=""

# Get configuration value by key
# Arguments:
#   $1 - Configuration key (hostname, timezone, username, ssh_port, ssh_key,
#                           auto_updates, enable_swap, enable_zram)
# Returns: The configuration value, or empty string if key not found
get_config() {
    local key="$1"
    
    case "$key" in
        hostname)
            echo "$CONFIG_HOSTNAME"
            ;;
        timezone)
            echo "$CONFIG_TIMEZONE"
            ;;
        username)
            echo "$CONFIG_USERNAME"
            ;;
        ssh_port)
            echo "$CONFIG_SSH_PORT"
            ;;
        ssh_key)
            echo "$CONFIG_SSH_KEY"
            ;;
        auto_updates)
            echo "$CONFIG_ENABLE_AUTO_UPDATES"
            ;;
        enable_swap)
            echo "$CONFIG_ENABLE_SWAP"
            ;;
        enable_zram)
            echo "$CONFIG_ENABLE_ZRAM"
            ;;
        enable_mlkem)
            echo "$CONFIG_ENABLE_MLKEM"
            ;;
        *)
            echo ""
            ;;
    esac
}

# Make prompts read from the terminal when stdin is not one, as in
# 'wget -qO- .../uservin.sh | sudo bash' where stdin is the script itself
attach_terminal_input() {
    [[ -t 0 ]] && return 0

    local tty="${TTY_DEVICE:-/dev/tty}"
    if ! { : < "$tty"; } 2>/dev/null; then
        return 1
    fi
    exec < "$tty"
}

# Show welcome banner with ASCII art and feature list
show_welcome() {
    echo -e "${CYAN}"
    echo -e '                           _       '
    echo -e '  _   _ ___  ___ _ ____   _(_)_ __  '
    echo -e ' | | | / __|/ _ \ '"'"'__\ \ / / | '"'"'_ \ '
    echo -e ' | |_| \__ \  __/ |   \ V /| | | | |'
    echo -e '  \__,_|___/\___|_|    \_/ |_|_| |_|'
    echo -e "${NC}"
    echo -e "${BOLD}Ubuntu Server Provisioning Wizard${NC}"
    echo ""
    echo -e "${CYAN}Features:${NC}"
    echo "  • System configuration (hostname, timezone)"
    echo "  • User setup with SSH key authentication"
    echo "  • SSH hardening (custom port, key-only auth)"
    echo "  • Firewall configuration (UFW)"
    echo "  • Automatic security updates"
    echo "  • Swap and Zram optimization"
    echo ""
    
    # A config file means there is nobody to ask
    [[ -n "${CONFIG_FILE:-}" ]] && return 0
    
    if prompt_yesno "Continue with configuration?" "y"; then
        return 0
    else
        log_info "Configuration cancelled by user"
        exit 0
    fi
}

# Run the interactive configuration wizard
run_wizard() {
    log_info "Starting configuration wizard..."
    
    # Step 1: Hostname
    local current_hostname
    current_hostname=$(hostname 2>/dev/null || echo "ubuntu-server")
    while true; do
        CONFIG_HOSTNAME=$(prompt_input "Enter hostname" "$current_hostname")
        if validate_hostname "$CONFIG_HOSTNAME"; then
            break
        fi
        log_error "Invalid hostname. Use alphanumeric characters, hyphens, and dots (for FQDNs)."
    done
    log_success "Hostname set to: $CONFIG_HOSTNAME"
    
    # Step 2: Timezone
    local current_timezone
    if [[ -f /etc/timezone ]]; then
        current_timezone=$(cat /etc/timezone)
    elif cmd_exists timedatectl; then
        current_timezone=$(timedatectl show --property=Timezone --value 2>/dev/null || echo "")
    fi
    current_timezone="${current_timezone:-UTC}"
    CONFIG_TIMEZONE=$(prompt_input "Enter timezone" "$current_timezone")
    log_success "Timezone set to: $CONFIG_TIMEZONE"
    
    # Step 3: Admin username
    while true; do
        CONFIG_USERNAME=$(prompt_input "Enter admin username" "admin")
        if validate_username "$CONFIG_USERNAME"; then
            break
        fi
        log_error "Invalid username. Must start with lowercase letter, use lowercase letters, numbers, hyphens, or underscores only (1-32 chars)."
    done
    log_success "Username set to: $CONFIG_USERNAME"
    
    # Step 4: SSH port
    while true; do
        CONFIG_SSH_PORT=$(prompt_input "Enter SSH port" "22")
        if validate_port "$CONFIG_SSH_PORT"; then
            break
        fi
        log_error "Invalid port. Must be a number between 1 and 65535."
    done
    log_success "SSH port set to: $CONFIG_SSH_PORT"
    
    # Step 5: SSH public key
    while true; do
        CONFIG_SSH_KEY=$(prompt_input "Enter SSH public key" "")
        if validate_ssh_key "$CONFIG_SSH_KEY"; then
            break
        fi
        log_error "Invalid SSH key. Must start with ssh-rsa, ssh-ed25519, ssh-dss, or ecdsa-sha2-nistp*."
    done
    log_success "SSH key configured"
    
    # Post-quantum key exchange is on by default; ML-KEM needs a custom OpenSSH
    log_info "ML-KEM replaces Ubuntu's OpenSSH with a build that apt will not patch"
    if prompt_yesno "Enable ML-KEM (FIPS 203)?" "n"; then
        CONFIG_ENABLE_MLKEM="true"
    else
        CONFIG_ENABLE_MLKEM="false"
    fi
    
    # Step 6: Automatic updates
    if prompt_yesno "Enable automatic security updates?" "y"; then
        CONFIG_ENABLE_AUTO_UPDATES="true"
        log_success "Automatic updates enabled"
    else
        CONFIG_ENABLE_AUTO_UPDATES="false"
        log_info "Automatic updates disabled"
    fi
    
    # Step 7: Swap/Zram configuration (auto-detect based on RAM)
    local mem_gb
    mem_gb=$(get_mem_gb)
    [[ "$mem_gb" -eq 0 ]] && mem_gb=4
    
    log_info "Detected ${mem_gb}GB RAM"
    
    if [[ $mem_gb -lt 4 ]]; then
        # RAM < 4GB: enable both zram and swap
        CONFIG_ENABLE_ZRAM="true"
        CONFIG_ENABLE_SWAP="true"
        log_info "Low memory system detected - enabling both Zram and Swap"
    elif [[ $mem_gb -ge 4 && $mem_gb -lt 8 ]]; then
        # RAM 4-8GB: enable zram only
        CONFIG_ENABLE_ZRAM="true"
        CONFIG_ENABLE_SWAP="false"
        log_info "Medium memory system detected - enabling Zram only"
    else
        # RAM >= 8GB: ask user
        echo ""
        echo -e "${CYAN}Swap Configuration:${NC}"
        if prompt_yesno "Enable Zram (compressed RAM swap)?" "y"; then
            CONFIG_ENABLE_ZRAM="true"
        else
            CONFIG_ENABLE_ZRAM="false"
        fi
        
        if prompt_yesno "Enable traditional swap file?" "n"; then
            CONFIG_ENABLE_SWAP="true"
        else
            CONFIG_ENABLE_SWAP="false"
        fi
    fi
    
    if [[ "$CONFIG_ENABLE_ZRAM" == "true" ]]; then
        log_success "Zram will be enabled"
    fi
    if [[ "$CONFIG_ENABLE_SWAP" == "true" ]]; then
        log_success "Swap will be enabled"
    fi
    
    # Step 8: Show configuration summary
    echo ""
    print_header "Configuration Summary"
    echo "  Hostname:           $CONFIG_HOSTNAME"
    echo "  Timezone:           $CONFIG_TIMEZONE"
    echo "  Username:           $CONFIG_USERNAME"
    echo "  SSH Port:           $CONFIG_SSH_PORT"
    echo "  SSH Key:            ${CONFIG_SSH_KEY:0:50}..."
    echo "  ML-KEM:             $CONFIG_ENABLE_MLKEM"
    echo "  Auto Updates:       $CONFIG_ENABLE_AUTO_UPDATES"
    echo "  Zram:               $CONFIG_ENABLE_ZRAM"
    echo "  Swap:               $CONFIG_ENABLE_SWAP"
    echo ""
    
    # Step 9: Confirm to proceed
    if prompt_yesno "Proceed with configuration?" "y"; then
        log_success "Configuration complete!"
        return 0
    else
        log_info "Configuration cancelled by user"
        exit 0
    fi
}

# Load configuration from INI file
# Arguments:
#   CONFIG_FILE - Global variable with path to config file
# Returns: 0 on success, 1 on failure
load_config_file() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        log_error "Configuration file not found: $CONFIG_FILE"
        return 1
    fi
    
    log_info "Parsing configuration file: $CONFIG_FILE"
    
    # Parse the INI file
    local known_sections="system user ssh security updates performance"
    local known_keys="system:hostname system:timezone user:username user:ssh_key ssh:port ssh:enable_mlkem security:enable_ufw security:enable_fail2ban updates:auto_updates performance:enable_swap performance:swap_size performance:enable_zram performance:enable_bbr"
    local section=""
    local swap_explicit=false
    while IFS= read -r line || [[ -n "$line" ]]; do
        # Strip inline comments (space + #) but preserve values containing #
        line=$(echo "$line" | sed 's/[[:space:]]#[^"]*$//')
        # Skip empty lines
        [[ "$line" =~ ^[[:space:]]*$ ]] && continue
        
        # Check for section header
        if [[ "$line" =~ ^\[([^]]+)\]$ ]]; then
            section="${BASH_REMATCH[1]}"
            case "$section" in
                system|user|ssh|security|updates|performance) ;;
                *) log_warn "  Unknown config section: [$section] (ignored)" ;;
            esac
            continue
        fi
        
        # Parse key=value pairs
        if [[ "$line" =~ ^[[:space:]]*([^=]+)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
            local key="${BASH_REMATCH[1]}"
            local value="${BASH_REMATCH[2]}"
            
            # Trim whitespace and remove trailing newlines
            key=$(echo -n "$key" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            value=$(echo -n "$value" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            
            # Map configuration values
            local full_key="$section:$key"
            case "$full_key" in
                "system:hostname")
                    CONFIG_HOSTNAME="$value"
                    log_info "  Hostname: $value"
                    ;;
                "system:timezone")
                    CONFIG_TIMEZONE="$value"
                    log_info "  Timezone: $value"
                    ;;
                "user:username")
                    CONFIG_USERNAME="$value"
                    log_info "  Username: $value"
                    ;;
                "user:ssh_key")
                    CONFIG_SSH_KEY="$value"
                    log_info "  SSH key configured"
                    ;;
                "ssh:port")
                    CONFIG_SSH_PORT="$value"
                    log_info "  SSH Port: $value"
                    ;;
                "ssh:enable_mlkem")
                    CONFIG_ENABLE_MLKEM="$value"
                    log_info "  ML-KEM: $value"
                    ;;
                "security:enable_ufw")
                    [[ "$value" == "true" ]] && log_info "  UFW: enabled"
                    ;;
                "security:enable_fail2ban")
                    [[ "$value" == "true" ]] && log_info "  Fail2ban: enabled"
                    ;;
                "updates:auto_updates")
                    CONFIG_ENABLE_AUTO_UPDATES="$value"
                    log_info "  Auto updates: $value"
                    ;;
                "performance:enable_swap")
                    CONFIG_ENABLE_SWAP="$value"
                    swap_explicit=true
                    log_info "  Swap: $value"
                    ;;
                "performance:swap_size")
                    # Legacy key: implies swap unless enable_swap is given
                    if [[ "$swap_explicit" != "true" ]]; then
                        CONFIG_ENABLE_SWAP="true"
                        log_info "  Swap: enabled"
                    fi
                    ;;
                "performance:enable_zram")
                    CONFIG_ENABLE_ZRAM="$value"
                    log_info "  Zram: $value"
                    ;;
                "performance:enable_bbr")
                    [[ "$value" == "true" ]] && log_info "  BBR: enabled"
                    ;;
                *)
                    log_warn "  Unknown config key: [$section] $key (ignored)"
                    ;;
            esac
        fi
    done < "$CONFIG_FILE"
    
    # Validate required fields
    if [[ -z "$CONFIG_HOSTNAME" ]]; then
        log_error "Missing required configuration: system.hostname"
        return 1
    fi
    
    if [[ -z "$CONFIG_USERNAME" ]]; then
        log_error "Missing required configuration: user.username"
        return 1
    fi
    
    if [[ -z "$CONFIG_SSH_KEY" ]]; then
        log_error "Missing required configuration: user.ssh_key"
        return 1
    fi
    
    # Set defaults for optional fields
    [[ -z "$CONFIG_TIMEZONE" ]] && CONFIG_TIMEZONE="UTC"
    [[ -z "$CONFIG_SSH_PORT" ]] && CONFIG_SSH_PORT="22"
    [[ -z "$CONFIG_ENABLE_AUTO_UPDATES" ]] && CONFIG_ENABLE_AUTO_UPDATES="true"
    [[ -z "$CONFIG_ENABLE_ZRAM" ]] && CONFIG_ENABLE_ZRAM="true"
    [[ -z "$CONFIG_ENABLE_SWAP" ]] && CONFIG_ENABLE_SWAP="true"
    [[ -z "$CONFIG_ENABLE_MLKEM" ]] && CONFIG_ENABLE_MLKEM="false"
    
    # Validate config values
    if ! validate_hostname "$CONFIG_HOSTNAME"; then
        log_error "Invalid hostname in config: $CONFIG_HOSTNAME"
        return 1
    fi
    
    if ! validate_username "$CONFIG_USERNAME"; then
        log_error "Invalid username in config: $CONFIG_USERNAME"
        return 1
    fi
    
    if ! validate_port "$CONFIG_SSH_PORT"; then
        log_error "Invalid SSH port in config: $CONFIG_SSH_PORT"
        return 1
    fi
    
    if ! validate_ssh_key "$CONFIG_SSH_KEY"; then
        log_error "Invalid SSH key in config"
        return 1
    fi
    
    if [[ -n "$CONFIG_TIMEZONE" ]] && ! timedatectl list-timezones 2>/dev/null | grep -q "^${CONFIG_TIMEZONE}$"; then
        log_error "Invalid timezone in config: $CONFIG_TIMEZONE"
        return 1
    fi
    
    log_success "Configuration loaded successfully"
    return 0
}

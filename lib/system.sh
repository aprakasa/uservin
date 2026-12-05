#!/bin/bash
#
# lib/system.sh - System configuration functions
#

# Source dependencies
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/wizard.sh"
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/safety.sh"

# OpenSSH target version for source compile
readonly OPENSSH_TARGET_VERSION="9.9p1"
readonly OPENSSH_SHA256="b343fbcdbff87f15b1986e6e15d6d4fc9a7d36066be6b7fb507087ba8f966c02"

# GitHub repo for pre-built OpenSSH .deb packages
readonly OPENSSH_DEB_REPO="aprakasa/uservin"

# SHA256 of each published .deb. It is pinned here because a checksum downloaded
# from the same release proves nothing about who put the file there.
# Update this after rebuilding with .github/workflows/build-openssh.yml.
get_openssh_deb_sha256() {
    case "$1" in
        openssh-9.9p1-ubuntu24.04-amd64.deb)
            echo "3b86789d0ac50f9e5075ce2df3faec7e4d6add2c5a0f4342fbeb28af3e17b1b8" ;;
        *) return 1 ;;
    esac
}

# update_system() - Update system packages
# Performs full system update including:
# - apt-get update
# - apt-get dist-upgrade
# - apt-get autoremove --purge
# - apt-get clean
update_system() {
    log_info "Updating system packages..."
    print_header "System Update"
    
    # Set non-interactive mode for unattended operation
    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "${YELLOW}[DRY-RUN]${NC} Would set DNS resolvers, then update and upgrade system packages"
        return 0
    fi

    export DEBIAN_FRONTEND=noninteractive

    log_info "Configuring DNS resolvers..."
    if [[ ! -f /etc/resolv.conf.bak ]]; then
        cp /etc/resolv.conf /etc/resolv.conf.bak 2>/dev/null || true
    fi
    cat > /etc/resolv.conf << 'DNS'
nameserver 1.1.1.1
nameserver 8.8.8.8
nameserver 2001:4860:4860::8888
DNS
    log_success "DNS set to Cloudflare (1.1.1.1) and Google (8.8.8.8)"

    log_info "Cleaning package cache..."
    rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin 2>/dev/null
    apt-get clean -qq 2>/dev/null || true

    log_info "Running apt-get update..."
    local _update_ok=false
    for _attempt in 1 2 3; do
        if execute_cmd "apt-get update -qq -o Acquire::Retries=3" "apt-get update (attempt ${_attempt}/3)"; then
            _update_ok=true
            break
        fi
        if [[ "$_attempt" -lt 3 ]]; then
            local _wait=$(( _attempt * 10 ))
            log_warn "apt-get update attempt ${_attempt} failed, retrying in ${_wait}s..."
            sleep "$_wait"
            rm -rf /var/lib/apt/lists/partial 2>/dev/null
        fi
    done
    if [[ "$_update_ok" != "true" ]]; then
        log_warn "apt-get update had errors, attempting to continue..."
    fi
    
    log_info "Running apt-get dist-upgrade..."
    local _dist_ok=false
    for _attempt in 1 2 3; do
        if execute_cmd "apt-get dist-upgrade -y -qq --fix-missing -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold'" "apt-get dist-upgrade (attempt ${_attempt}/3)"; then
            _dist_ok=true
            break
        fi
        if [[ "$_attempt" -lt 3 ]]; then
            local _wait=$(( _attempt * 15 ))
            log_warn "dist-upgrade attempt ${_attempt} failed, retrying in ${_wait}s..."
            sleep "$_wait"
            apt-get update -qq 2>/dev/null || true
        fi
    done
    if [[ "$_dist_ok" != "true" ]]; then
        log_error "Failed to upgrade packages after 3 attempts"
        return 1
    fi
    
    log_info "Removing unnecessary packages..."
    if ! execute_cmd "apt-get autoremove --purge -y -qq" "apt-get autoremove --purge"; then
        log_warn "Failed to remove some unnecessary packages"
    fi
    
    log_info "Cleaning package cache..."
    if ! execute_cmd "apt-get clean" "apt-get clean"; then
        log_warn "Failed to clean package cache"
    fi
    
    log_success "System packages updated successfully"
    return 0
}

# install_packages() - Install essential packages
# Installs core utilities and security packages
install_packages() {
    log_info "Installing essential packages..."
    print_header "Package Installation"
    
    # Define package groups
    local core_packages="curl git unzip zip nano htop tree"
    local security_packages="ufw fail2ban"
    local auto_update_packages="unattended-upgrades apt-listchanges"
    local util_packages="bc"
    
    # Combine all packages
    local all_packages="$core_packages $security_packages $auto_update_packages $util_packages"
    
    # Check if zram-tools is available (Ubuntu 22.04+)
    if [[ "$(get_config "enable_zram")" == "true" ]] && apt-cache show zram-tools &>/dev/null; then
        log_verbose "zram-tools is available, adding to install list"
        all_packages="$all_packages zram-tools"
    else
        log_verbose "Not installing zram-tools"
    fi
    
    # Install packages using execute_cmd
    log_verbose "Installing packages: $all_packages"
    if execute_cmd "DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $all_packages" "Installing essential packages"; then
        log_success "Essential packages installed successfully"
        
        # Upgrade OpenSSH to version with post-quantum support
        upgrade_openssh
        
        return 0
    else
        log_error "Failed to install some packages"
        return 1
    fi
}

upgrade_openssh() {
    # Ubuntu's OpenSSH already does post-quantum key exchange (sntrup761) and
    # gets security patches from apt, so replace it only on request
    if [[ "$(get_config "enable_mlkem")" != "true" ]]; then
        log_info "Keeping Ubuntu's OpenSSH (ML-KEM not requested)"
        return 0
    fi

    if ssh -Q kex 2>/dev/null | grep -qxF mlkem768x25519-sha256; then
        log_success "OpenSSH already supports ML-KEM"
        return 0
    fi

    local current_version
    current_version=$(ssh -V 2>&1 | grep -oP 'OpenSSH_\K[0-9]+\.[0-9]+' || echo "0.0")
    
    log_info "OpenSSH $current_version does not support ML-KEM (requires 9.9+)"
    
    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "${YELLOW}[DRY-RUN]${NC} Would upgrade OpenSSH (apt, pre-built .deb, or source compile)"
        return 0
    fi

    local available_version
    local apt_candidate
    apt_candidate=$(apt-cache policy openssh-server 2>/dev/null | grep Candidate | awk '{print $2}')
    available_version=$(echo "$apt_candidate" | sed 's/^[0-9]*://' | grep -oP '^[0-9]+\.[0-9]+' || echo "0.0")
    
    if [[ "$(printf '%s\n' "$available_version" "$current_version" | sort -V | head -n1)" = "$available_version" ]] && [[ "$available_version" != "$current_version" ]] && [[ "$(printf '%s\n' "$available_version" "9.9" | sort -V | head -n1)" = "9.9" ]]; then
        print_header "OpenSSH Upgrade (apt)"
        log_info "Newer OpenSSH $available_version available in repos with ML-KEM support, upgrading..."
        
        if [[ -f /etc/ssh/sshd_config ]]; then
            backup_file /etc/ssh/sshd_config
        fi
        
        if execute_cmd "DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server openssh-client" "Upgrading OpenSSH via apt"; then
            local new_version
            new_version=$(ssh -V 2>&1 | grep -oP 'OpenSSH_\K[0-9]+\.[0-9]+' || echo "unknown")
            log_success "OpenSSH upgraded to $new_version"
        else
            log_warn "Failed to upgrade OpenSSH via apt"
        fi
        return 0
    fi
    
    log_info "Repository doesn't have OpenSSH 9.9+, trying pre-built package"

    if [[ -f /etc/ssh/sshd_config ]]; then
        backup_file /etc/ssh/sshd_config
    fi

    if download_openssh_deb; then
        return 0
    fi

    log_info "Pre-built package not available, will compile from source"
    
    if compile_openssh_from_source; then
        if install_openssh_binaries; then
            local new_version
            new_version=$(ssh -V 2>&1 | grep -oP 'OpenSSH_\K[0-9]+\.[0-9]+' || echo "unknown")
            log_success "OpenSSH upgraded to $new_version with post-quantum support"
            
            if sshd -T -o "kexalgorithms=+mlkem768x25519-sha256" 2>/dev/null | grep -q mlkem; then
                log_success "ML-KEM post-quantum key exchange confirmed available"
            elif ssh -Q kex 2>/dev/null | grep -q mlkem; then
                log_success "ML-KEM post-quantum key exchange confirmed available"
            fi
        else
            log_warn "Failed to install compiled OpenSSH binaries"
        fi
    else
        log_warn "Failed to compile OpenSSH from source"
        log_info "Continuing with Ubuntu's OpenSSH, without ML-KEM"
    fi
    
    return 0
}

compile_openssh_from_source() {
    local openssh_version="$OPENSSH_TARGET_VERSION"
    local tar_url="https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-${openssh_version}.tar.gz"
    local expected_sha256="$OPENSSH_SHA256"
    local build_dir
    build_dir=$(mktemp -d "${TMPDIR:-/tmp}/openssh-build.XXXXXX")
    chmod 700 "$build_dir"
    local src_dir="$build_dir/openssh-${openssh_version}"

    log_info "Compiling OpenSSH $openssh_version from source..."
    print_header "OpenSSH Source Compile"

    if [[ -f "/usr/local/sbin/sshd" ]]; then
        local installed_version
        installed_version=$(/usr/local/sbin/sshd -V 2>&1 | grep -oP 'OpenSSH_\K[0-9]+\.[0-9]+' || echo "0.0")
        if [[ "$installed_version" == "${openssh_version%%p*}" ]]; then
            log_success "OpenSSH $openssh_version already installed to /usr/local"
            return 0
        fi
    fi

    mkdir -p "$build_dir"

    log_verbose "Fixing any broken package state..."
    execute_cmd "DEBIAN_FRONTEND=noninteractive apt-get install -f -y -qq" "Fixing broken dependencies"

    log_verbose "Installing build dependencies..."
    if ! execute_cmd "DEBIAN_FRONTEND=noninteractive apt-get install -y -qq build-essential libssl-dev zlib1g-dev libpam0g-dev libkrb5-dev libedit-dev libselinux1-dev" "Installing build dependencies"; then
        log_error "Failed to install build dependencies"
        return 1
    fi

    log_verbose "Downloading OpenSSH $openssh_version..."
    if ! execute_cmd "curl -fSL -o $build_dir/openssh.tar.gz $tar_url" "Downloading OpenSSH source"; then
        log_error "Failed to download OpenSSH source"
        return 1
    fi

    log_verbose "Verifying SHA256 checksum..."
    local actual_sha256
    actual_sha256=$(sha256sum "$build_dir/openssh.tar.gz" | awk '{print $1}')
    if [[ "$actual_sha256" != "$expected_sha256" ]]; then
        log_error "SHA256 checksum mismatch for openssh-${openssh_version}.tar.gz"
        log_error "Expected: $expected_sha256"
        log_error "Got:      $actual_sha256"
        rm -f "$build_dir/openssh.tar.gz"
        return 1
    fi
    log_verbose "SHA256 checksum verified"
    
    if [[ ! -d "$src_dir" ]]; then
        log_verbose "Extracting source..."
        if ! execute_cmd "tar -xzf $build_dir/openssh.tar.gz -C $build_dir" "Extracting OpenSSH source"; then
            log_error "Failed to extract OpenSSH source"
            return 1
        fi
    else
        log_verbose "Source already extracted"
    fi
    
    if [[ ! -f "$src_dir/Makefile" ]]; then
        log_verbose "Configuring OpenSSH..."
        if ! execute_cmd "cd $src_dir && ./configure --prefix=/usr/local --with-pam --with-privsep-path=/run/sshd --with-pid-dir=/run" "Configuring OpenSSH build"; then
            log_error "Failed to configure OpenSSH"
            return 1
        fi
    else
        log_verbose "OpenSSH already configured"
    fi
    
    if [[ ! -f "$src_dir/sshd" ]]; then
        log_verbose "Compiling OpenSSH..."
        if ! execute_cmd "make -C $src_dir -j\$(nproc)" "Compiling OpenSSH (this may take a few minutes)"; then
            log_error "Failed to compile OpenSSH"
            return 1
        fi
    else
        log_verbose "OpenSSH already compiled"
    fi
    
    log_verbose "Installing to /usr/local prefix..."
    if ! execute_cmd "make -C $src_dir install" "Installing OpenSSH to /usr/local"; then
        log_error "Failed to install OpenSSH"
        return 1
    fi
    
    log_success "OpenSSH $openssh_version compiled and installed to /usr/local"
    return 0
}

install_openssh_binaries() {
    log_info "Installing compiled OpenSSH binaries to system paths..."
    
    local binaries="sshd ssh scp sftp ssh-keygen ssh-add ssh-agent ssh-keyscan"
    for binary in $binaries; do
        local src="/usr/local/sbin/$binary"
        [[ ! -f "$src" ]] && src="/usr/local/bin/$binary"
        [[ ! -f "$src" ]] && continue
        
        local dest="/usr/sbin/$binary"
        [[ "$binary" != "sshd" ]] && dest="/usr/bin/$binary"
        
        log_verbose "Installing $binary: $src -> $dest"
        install -m 755 "$src" "$dest" || log_warn "Failed to install $binary"
    done
    
    local libexec_binaries="sftp-server ssh-keysign ssh-pkcs11-helper"
    for binary in $libexec_binaries; do
        local src="/usr/local/libexec/$binary"
        local dest="/usr/lib/openssh/$binary"
        if [[ -f "$src" ]]; then
            log_verbose "Installing $binary: $src -> $dest"
            install -m 755 "$src" "$dest" || log_warn "Failed to install $binary"
        fi
    done
    
    local sshd_session="/usr/local/libexec/sshd-session"
    if [[ -f "$sshd_session" ]]; then
        log_verbose "Installing sshd-session (required by OpenSSH 9.9+)"
        mkdir -p /usr/libexec
        install -m 755 "$sshd_session" /usr/libexec/sshd-session || log_warn "Failed to install sshd-session"
    fi
    
    log_verbose "Symlinking config and host keys..."
    mkdir -p /usr/local/etc
    ln -sf /etc/ssh/sshd_config /usr/local/etc/sshd_config
    for keyfile in ssh_host_rsa_key ssh_host_ecdsa_key ssh_host_ed25519_key; do
        if [[ -f "/etc/ssh/$keyfile" ]]; then
            ln -sf "/etc/ssh/$keyfile" "/usr/local/etc/$keyfile"
        fi
    done
    
    log_verbose "Switching from ssh.socket to ssh.service..."
    disable_ssh_socket
    execute_cmd "systemctl start ssh" "Starting ssh.service"
    
    log_success "OpenSSH binaries installed to system paths"
    return 0
}

get_openssh_deb_filename() {
    local arch
    arch=$(dpkg-architecture -qDEB_BUILD_ARCH 2>/dev/null || echo "amd64")
    local ubuntu_ver
    ubuntu_ver=$(detect_ubuntu_version 2>/dev/null || echo "24.04")
    echo "openssh-${OPENSSH_TARGET_VERSION}-ubuntu${ubuntu_ver}-${arch}.deb"
}

get_openssh_deb_url() {
    local filename
    filename=$(get_openssh_deb_filename)
    local ubuntu_ver
    ubuntu_ver=$(detect_ubuntu_version 2>/dev/null || echo "24.04")
    local tag="openssh-${OPENSSH_TARGET_VERSION}-ubuntu${ubuntu_ver}"
    echo "https://github.com/${OPENSSH_DEB_REPO}/releases/download/${tag}/${filename}"
}

download_openssh_deb() {
    local deb_url
    deb_url=$(get_openssh_deb_url)
    local deb_file
    deb_file=$(get_openssh_deb_filename)

    log_info "Trying pre-built OpenSSH package from GitHub Releases..."
    print_header "OpenSSH Pre-built Package"

    local expected_sha256
    if ! expected_sha256=$(get_openssh_deb_sha256 "$deb_file"); then
        log_info "No verified package for this system ($deb_file)"
        return 1
    fi

    # A private directory: fixed names under /tmp could be planted by another user
    local work_dir
    work_dir=$(mktemp -d "${TMPDIR:-/tmp}/openssh-deb.XXXXXX") || return 1
    local tmp_deb="$work_dir/$deb_file"
    local extract_dir="$work_dir/root"

    if ! execute_cmd "curl -fSL -o $tmp_deb $deb_url" "Downloading OpenSSH .deb package"; then
        log_verbose "Pre-built package not available at $deb_url"
        rm -rf "$work_dir"
        return 1
    fi

    log_verbose "Verifying .deb SHA256 checksum..."
    local actual_sha256
    actual_sha256=$(sha256sum "$tmp_deb" | awk '{print $1}')
    if [[ "$actual_sha256" != "$expected_sha256" ]]; then
        log_error "SHA256 checksum mismatch for $deb_file"
        log_error "Expected: $expected_sha256"
        log_error "Got:      $actual_sha256"
        rm -rf "$work_dir"
        return 1
    fi
    log_verbose "SHA256 checksum verified"

    log_info "Extracting OpenSSH binaries from package..."
    mkdir -p "$extract_dir"

    if ! execute_cmd "dpkg-deb -x $tmp_deb $extract_dir" "Extracting .deb contents"; then
        log_error "Failed to extract .deb package"
        rm -rf "$work_dir"
        return 1
    fi

    log_info "Installing OpenSSH binaries to /usr/local..."
    for binary in sshd ssh-keysign ssh-pkcs11-helper ssh-sk-helper; do
        local src="$extract_dir/usr/sbin/$binary"
        [[ ! -f "$src" ]] && src="$extract_dir/usr/libexec/$binary"
        if [[ -f "$src" ]]; then
            install -m 755 "$src" "/usr/local/sbin/$binary" || log_warn "Failed to install $binary"
        fi
    done

    for binary in ssh scp sftp ssh-keygen ssh-add ssh-agent ssh-keyscan; do
        local src="$extract_dir/usr/bin/$binary"
        if [[ -f "$src" ]]; then
            install -m 755 "$src" "/usr/local/bin/$binary" || log_warn "Failed to install $binary"
        fi
    done

    for binary in sftp-server ssh-keysign ssh-pkcs11-helper ssh-sk-helper; do
        local src="$extract_dir/usr/libexec/$binary"
        if [[ -f "$src" ]]; then
            mkdir -p /usr/local/libexec
            install -m 755 "$src" "/usr/local/libexec/$binary" || log_warn "Failed to install $binary"
        fi
    done

    local sshd_session="$extract_dir/usr/libexec/sshd-session"
    if [[ -f "$sshd_session" ]]; then
        mkdir -p /usr/local/libexec
        install -m 755 "$sshd_session" "/usr/local/libexec/sshd-session" || log_warn "Failed to install sshd-session"
    fi

    if ! install_openssh_binaries; then
        log_warn "Failed to install OpenSSH binaries to system paths"
        rm -rf "$work_dir"
        return 1
    fi

    rm -rf "$work_dir"

    local new_version
    new_version=$(ssh -V 2>&1 | grep -oP 'OpenSSH_\K[0-9]+\.[0-9]+' || echo "unknown")
    log_success "OpenSSH installed to $new_version via pre-built package"

    if ssh -Q kex 2>/dev/null | grep -q mlkem; then
        log_success "ML-KEM post-quantum key exchange confirmed available"
    fi

    return 0
}

# set_timezone() - Set system timezone
# Gets timezone from configuration and sets it using timedatectl
set_timezone() {
    local timezone
    timezone=$(get_config "timezone")
    
    # Default to UTC if not configured
    if [[ -z "$timezone" ]]; then
        log_warn "No timezone configured, defaulting to UTC"
        timezone="UTC"
    fi
    
    log_info "Setting timezone to: $timezone"
    print_header "Timezone Configuration"
    
    # Validate timezone exists
    if ! timedatectl list-timezones | grep -q "^${timezone}$"; then
        log_error "Invalid timezone: $timezone"
        return 1
    fi
    
    # Set timezone using execute_cmd
    if execute_cmd "timedatectl set-timezone '$timezone'" "Setting timezone to $timezone"; then
        log_success "Timezone set to: $timezone"
        
        # Verify and log current timezone
        local current_timezone
        current_timezone=$(timedatectl show --property=Timezone --value 2>/dev/null || echo "unknown")
        log_verbose "Current timezone verified: $current_timezone"
        
        return 0
    else
        log_error "Failed to set timezone to: $timezone"
        return 1
    fi
}

# set_hostname() - Set system hostname
# Gets hostname from configuration and updates system hostname and hosts file
set_hostname() {
    local hostname
    hostname=$(get_config "hostname")
    
    # Validate hostname
    if [[ -z "$hostname" ]]; then
        log_error "No hostname configured"
        return 1
    fi
    
    if ! validate_hostname "$hostname"; then
        log_error "Invalid hostname format: $hostname"
        log_error "Hostname must start/end with alphanumeric, can contain hyphens and dots"
        return 1
    fi
    
    log_info "Setting hostname to: $hostname"
    print_header "Hostname Configuration"
    
    # Backup /etc/hosts before modifying
    protect_file /etc/hosts || return 1
    protect_file /etc/hostname || return 1
    
    # Set hostname using hostnamectl
    if ! execute_cmd "hostnamectl set-hostname '$hostname'" "Setting hostname to $hostname"; then
        log_error "Failed to set hostname"
        return 1
    fi
    
    # Update /etc/hostname file
    if ! execute_cmd "echo '$hostname' > /etc/hostname" "Updating /etc/hostname"; then
        log_warn "Failed to update /etc/hostname"
    fi
    
    # Update /etc/hosts with proper entries
    log_verbose "Updating /etc/hosts..."
    
    # Write /etc/hosts directly (avoid passing multi-line content through execute_cmd)
    log_verbose "Writing /etc/hosts..."
    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "${YELLOW}[DRY-RUN]${NC} Would update /etc/hosts with hostname $hostname"
    else
        if ! cat > /etc/hosts << EOF
127.0.0.1 localhost $hostname
127.0.1.1 $hostname

# The following lines are desirable for IPv6 capable hosts
::1     localhost ip6-localhost ip6-loopback
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters
EOF
        then
            log_error "Failed to update /etc/hosts"
            return 1
        fi
        log_success "Hostname set to: $hostname"
        log_verbose "Updated /etc/hosts with new hostname"
    fi
    return 0
}

#!/bin/bash
#
# Archive Streamer Setup Script for Raspberry Pi
# This script sets up the complete media server environment
#

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_status() { echo -e "${BLUE}[*]${NC} $1"; }
print_success() { echo -e "${GREEN}[✓]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[!]${NC} $1"; }
print_error() { echo -e "${RED}[✗]${NC} $1"; }

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║           Archive Streamer - Raspberry Pi Setup              ║"
echo "║        Public Domain Media Server with Plex Integration      ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

# Check if running as root
if [ "$EUID" -eq 0 ]; then
    print_error "Please do not run this script as root. Run as your normal user."
    exit 1
fi

# Configuration
INSTALL_DIR="$HOME/archive-streamer"
PLEX_MOUNT="/mnt/plex"
SERVICE_NAME="archive-streamer"

# Detect flash drive
detect_flash_drive() {
    print_status "Detecting USB flash drive..."
    
    # List available block devices
    echo ""
    lsblk -o NAME,SIZE,TYPE,MOUNTPOINT | grep -E "disk|part"
    echo ""
    
    # Find likely USB drives (not mmcblk which is SD card)
    USB_DEVICES=$(lsblk -dpno NAME,SIZE,TYPE | grep disk | grep -v mmcblk | awk '{print $1}')
    
    if [ -z "$USB_DEVICES" ]; then
        print_warning "No USB drive detected. Please insert a USB flash drive and run setup again."
        print_warning "Continuing with default path: $PLEX_MOUNT"
        return
    fi
    
    echo "Detected USB devices:"
    for dev in $USB_DEVICES; do
        size=$(lsblk -dno SIZE "$dev")
        echo "  $dev ($size)"
    done
    echo ""
    
    read -p "Enter the device to use (e.g., /dev/sda) or press Enter for default [$PLEX_MOUNT]: " USB_DEVICE
    
    if [ -n "$USB_DEVICE" ]; then
        FLASH_DRIVE="$USB_DEVICE"
        print_success "Will configure $FLASH_DRIVE as Plex media storage"
    fi
}

# Step 1: System Updates
print_status "Step 1/7: Updating system packages..."
sudo apt update && sudo apt upgrade -y
print_success "System updated"

# Step 2: Install Dependencies
print_status "Step 2/7: Installing dependencies..."
sudo apt install -y python3 python3-pip python3-venv git ntfs-3g exfat-fuse

# Check if pip packages need --break-system-packages flag (Debian 12+)
PIP_FLAGS=""
if python3 -c "import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)" 2>/dev/null; then
    PIP_FLAGS="--break-system-packages"
fi

print_success "Dependencies installed"

# Step 3: Detect and Configure Flash Drive
print_status "Step 3/7: Configuring storage..."
detect_flash_drive

# Create mount point
sudo mkdir -p "$PLEX_MOUNT"
sudo chown $USER:$USER "$PLEX_MOUNT"

# If a flash drive was selected, set up mounting
if [ -n "$FLASH_DRIVE" ]; then
    # Detect partition (usually first partition)
    PARTITION="${FLASH_DRIVE}1"
    if [ ! -b "$PARTITION" ]; then
        PARTITION="$FLASH_DRIVE"
    fi
    
    # Get UUID for fstab
    UUID=$(sudo blkid -s UUID -o value "$PARTITION" 2>/dev/null || echo "")
    
    if [ -n "$UUID" ]; then
        # Detect filesystem type
        FSTYPE=$(sudo blkid -s TYPE -o value "$PARTITION" 2>/dev/null || echo "auto")
        
        # Add to fstab if not already there
        if ! grep -q "$UUID" /etc/fstab; then
            print_status "Adding USB drive to fstab for auto-mount..."
            echo "UUID=$UUID $PLEX_MOUNT $FSTYPE defaults,nofail,x-systemd.device-timeout=5 0 2" | sudo tee -a /etc/fstab
        fi
        
        # Mount now
        sudo mount -a 2>/dev/null || sudo mount "$PARTITION" "$PLEX_MOUNT"
        print_success "Flash drive mounted at $PLEX_MOUNT"
    else
        print_warning "Could not get UUID. You may need to mount manually."
    fi
fi

# Create Plex directory structure
mkdir -p "$PLEX_MOUNT/Movies"
mkdir -p "$PLEX_MOUNT/TV Shows"
mkdir -p "$PLEX_MOUNT/Downloads"
print_success "Plex directories created"

# Step 4: Install Archive Streamer
print_status "Step 4/7: Setting up Archive Streamer..."

# Create virtual environment
cd "$INSTALL_DIR"
python3 -m venv venv
source venv/bin/activate

# Install Python packages
pip install --upgrade pip
pip install -r requirements.txt

deactivate
print_success "Archive Streamer installed"

# Step 5: Create systemd service
print_status "Step 5/7: Creating system service..."

sudo tee /etc/systemd/system/${SERVICE_NAME}.service > /dev/null << EOF
[Unit]
Description=Archive Streamer - Public Domain Media Server
After=network.target

[Service]
Type=simple
User=$USER
WorkingDirectory=$INSTALL_DIR/backend
Environment="PLEX_MOVIES_DIR=$PLEX_MOUNT/Movies"
Environment="PLEX_TV_DIR=$PLEX_MOUNT/TV Shows"
Environment="DOWNLOAD_DIR=$PLEX_MOUNT/Downloads"
ExecStart=$INSTALL_DIR/venv/bin/gunicorn --bind 0.0.0.0:5000 --workers 2 app:app
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable ${SERVICE_NAME}
sudo systemctl start ${SERVICE_NAME}
print_success "Service created and started"

# Step 6: Configure Firewall (if ufw is installed)
print_status "Step 6/7: Configuring firewall..."
if command -v ufw &> /dev/null; then
    sudo ufw allow 5000/tcp comment "Archive Streamer"
    sudo ufw allow 32400/tcp comment "Plex Media Server"
    print_success "Firewall configured"
else
    print_warning "UFW not installed, skipping firewall configuration"
fi

# Step 7: Display Remote Access Options
print_status "Step 7/7: Remote Access Setup..."
echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║                    Remote Access Options                     ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""
echo "To access Archive Streamer from anywhere, you have several options:"
echo ""
echo "${YELLOW}Option 1: Cloudflare Tunnel (Recommended - Free)${NC}"
echo "  1. Create a free Cloudflare account at https://cloudflare.com"
echo "  2. Install cloudflared:"
echo "     curl -L https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-arm64 -o cloudflared"
echo "     sudo mv cloudflared /usr/local/bin/"
echo "     sudo chmod +x /usr/local/bin/cloudflared"
echo "  3. Authenticate: cloudflared tunnel login"
echo "  4. Create tunnel: cloudflared tunnel create archive-streamer"
echo "  5. Run: cloudflared tunnel --url http://localhost:5000"
echo ""
echo "${YELLOW}Option 2: Tailscale (Free for personal use)${NC}"
echo "  1. Install: curl -fsSL https://tailscale.com/install.sh | sh"
echo "  2. Connect: sudo tailscale up"
echo "  3. Access via Tailscale IP on any device with Tailscale"
echo ""
echo "${YELLOW}Option 3: Local Network Only${NC}"
echo "  Access from any device on your home network"
echo ""

# Get local IP
LOCAL_IP=$(hostname -I | awk '{print $1}')

echo "╔══════════════════════════════════════════════════════════════╗"
echo "║                    Setup Complete! 🎉                        ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""
echo "Archive Streamer is now running!"
echo ""
echo "  ${GREEN}Local Access:${NC}    http://$LOCAL_IP:5000"
echo "  ${GREEN}Plex Movies:${NC}     $PLEX_MOUNT/Movies"
echo "  ${GREEN}Plex TV Shows:${NC}   $PLEX_MOUNT/TV Shows"
echo ""
echo "Service commands:"
echo "  sudo systemctl status $SERVICE_NAME   # Check status"
echo "  sudo systemctl restart $SERVICE_NAME  # Restart"
echo "  sudo systemctl stop $SERVICE_NAME     # Stop"
echo "  journalctl -u $SERVICE_NAME -f        # View logs"
echo ""
echo "${YELLOW}Next Steps:${NC}"
echo "  1. Install Plex Media Server if not already installed"
echo "  2. Point Plex to $PLEX_MOUNT/Movies and $PLEX_MOUNT/TV Shows"
echo "  3. Set up remote access using one of the options above"
echo "  4. Visit http://$LOCAL_IP:5000 to start adding media!"
echo ""

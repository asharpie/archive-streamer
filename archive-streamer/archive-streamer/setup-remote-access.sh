#!/bin/bash
#
# Cloudflare Tunnel Setup for Archive Streamer
# This provides FREE remote access from anywhere
#

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${BLUE}[*]${NC} $1"; }
print_success() { echo -e "${GREEN}[✓]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[!]${NC} $1"; }
print_error() { echo -e "${RED}[✗]${NC} $1"; }

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║         Cloudflare Tunnel Setup for Remote Access            ║"
echo "║              Access Archive Streamer from Anywhere           ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

# Detect architecture
ARCH=$(uname -m)
case $ARCH in
    aarch64|arm64)
        CLOUDFLARED_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-arm64"
        ;;
    armv7l|armhf)
        CLOUDFLARED_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-arm"
        ;;
    x86_64)
        CLOUDFLARED_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64"
        ;;
    *)
        print_error "Unsupported architecture: $ARCH"
        exit 1
        ;;
esac

# Step 1: Install cloudflared
print_status "Installing cloudflared..."

if command -v cloudflared &> /dev/null; then
    print_success "cloudflared is already installed"
else
    curl -L "$CLOUDFLARED_URL" -o /tmp/cloudflared
    sudo mv /tmp/cloudflared /usr/local/bin/cloudflared
    sudo chmod +x /usr/local/bin/cloudflared
    print_success "cloudflared installed"
fi

# Step 2: Check if already authenticated
print_status "Checking authentication status..."
echo ""
echo "${YELLOW}You have two options for Cloudflare Tunnel:${NC}"
echo ""
echo "1. ${GREEN}Quick Tunnel (Temporary)${NC} - No account needed"
echo "   - Creates a random URL like https://xxxxx.trycloudflare.com"
echo "   - URL changes each time you restart"
echo "   - Good for testing"
echo ""
echo "2. ${GREEN}Named Tunnel (Permanent)${NC} - Requires free Cloudflare account"
echo "   - Use your own domain or Cloudflare subdomain"
echo "   - URL stays the same forever"
echo "   - Recommended for regular use"
echo ""

read -p "Choose option (1 or 2): " TUNNEL_OPTION

if [ "$TUNNEL_OPTION" = "1" ]; then
    # Quick Tunnel
    echo ""
    print_status "Starting Quick Tunnel..."
    echo ""
    echo "${YELLOW}Your temporary public URL will appear below.${NC}"
    echo "${YELLOW}Press Ctrl+C to stop the tunnel.${NC}"
    echo ""
    cloudflared tunnel --url http://localhost:5000
    
elif [ "$TUNNEL_OPTION" = "2" ]; then
    # Named Tunnel Setup
    echo ""
    print_status "Setting up Named Tunnel..."
    echo ""
    echo "First, you need to authenticate with Cloudflare."
    echo "A browser window will open. Log in to your Cloudflare account."
    echo ""
    read -p "Press Enter to continue..."
    
    cloudflared tunnel login
    print_success "Authenticated with Cloudflare"
    
    echo ""
    read -p "Enter a name for your tunnel (e.g., 'archive-streamer'): " TUNNEL_NAME
    TUNNEL_NAME=${TUNNEL_NAME:-archive-streamer}
    
    # Create tunnel
    print_status "Creating tunnel '$TUNNEL_NAME'..."
    cloudflared tunnel create "$TUNNEL_NAME"
    
    # Get tunnel ID
    TUNNEL_ID=$(cloudflared tunnel list | grep "$TUNNEL_NAME" | awk '{print $1}')
    
    if [ -z "$TUNNEL_ID" ]; then
        print_error "Failed to get tunnel ID"
        exit 1
    fi
    
    print_success "Tunnel created with ID: $TUNNEL_ID"
    
    # Create config file
    CONFIG_DIR="$HOME/.cloudflared"
    mkdir -p "$CONFIG_DIR"
    
    cat > "$CONFIG_DIR/config.yml" << EOF
tunnel: $TUNNEL_ID
credentials-file: $CONFIG_DIR/$TUNNEL_ID.json

ingress:
  - hostname: "*"
    service: http://localhost:5000
  - service: http_status:404
EOF
    
    print_success "Config file created at $CONFIG_DIR/config.yml"
    
    echo ""
    echo "${YELLOW}DNS Setup Options:${NC}"
    echo ""
    echo "1. If you have a domain on Cloudflare, run:"
    echo "   cloudflared tunnel route dns $TUNNEL_NAME your-subdomain.yourdomain.com"
    echo ""
    echo "2. To use a free *.cfargotunnel.com domain, the tunnel will be accessible at:"
    echo "   https://$TUNNEL_ID.cfargotunnel.com"
    echo ""
    
    # Create systemd service for persistent tunnel
    print_status "Creating systemd service for persistent tunnel..."
    
    sudo tee /etc/systemd/system/cloudflared-tunnel.service > /dev/null << EOF
[Unit]
Description=Cloudflare Tunnel for Archive Streamer
After=network.target archive-streamer.service

[Service]
Type=simple
User=$USER
ExecStart=/usr/local/bin/cloudflared tunnel run $TUNNEL_NAME
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
    
    sudo systemctl daemon-reload
    sudo systemctl enable cloudflared-tunnel
    sudo systemctl start cloudflared-tunnel
    
    print_success "Cloudflare tunnel service started"
    
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║                 Tunnel Setup Complete! 🎉                    ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""
    echo "Your tunnel is now running!"
    echo ""
    echo "Service commands:"
    echo "  sudo systemctl status cloudflared-tunnel   # Check status"
    echo "  sudo systemctl restart cloudflared-tunnel  # Restart"
    echo "  journalctl -u cloudflared-tunnel -f        # View logs"
    echo ""
    echo "To set up a custom domain:"
    echo "  cloudflared tunnel route dns $TUNNEL_NAME subdomain.yourdomain.com"
    echo ""
else
    print_error "Invalid option"
    exit 1
fi

# 🎬 Archive Streamer

A self-hosted media streaming solution for Raspberry Pi that searches Archive.org's vast collection of public domain films, downloads them to your Plex library, and provides remote access from anywhere - all for free!

![Archive Streamer](https://img.shields.io/badge/Platform-Raspberry%20Pi-red) ![License](https://img.shields.io/badge/License-MIT-green) ![Python](https://img.shields.io/badge/Python-3.9+-blue)

## ✨ Features

- **🔍 Search Archive.org** - Browse thousands of public domain films, documentaries, classic TV, and educational content
- **📱 Beautiful Interface** - Elegant, responsive web UI that works on desktop and mobile
- **⬇️ One-Click Downloads** - Add media directly to your Plex library with a single click
- **🌐 Remote Access** - Free remote access via Cloudflare Tunnel (no port forwarding needed!)
- **📺 Plex Integration** - Downloads go directly to your Plex library folders
- **🎯 Smart Deduplication** - No duplicate results cluttering your searches

## 📋 Requirements

- Raspberry Pi 3B+ or newer (Pi 4 recommended)
- 16GB+ MicroSD card
- USB Flash Drive or External HDD for media storage
- Raspberry Pi OS (64-bit recommended)
- Internet connection

## 🚀 Quick Start

### 1. Clone the Repository

```bash
cd ~
git clone https://github.com/yourusername/archive-streamer.git
cd archive-streamer
```

Or download and extract manually:

```bash
cd ~
# Copy the archive-streamer folder to your Pi
```

### 2. Run Setup Script

```bash
chmod +x setup.sh
./setup.sh
```

The setup script will:
- Install all dependencies
- Detect and configure your USB storage
- Create the Plex directory structure
- Set up Archive Streamer as a system service
- Configure the firewall

### 3. Access the Interface

After setup, access Archive Streamer at:
```
http://<your-pi-ip>:5000
```

Find your Pi's IP with: `hostname -I`

## 🌐 Remote Access Setup

To access Archive Streamer from your phone or anywhere outside your home:

### Option 1: Cloudflare Tunnel (Recommended - Free)

```bash
chmod +x setup-remote-access.sh
./setup-remote-access.sh
```

Choose "Quick Tunnel" for immediate testing, or "Named Tunnel" for a permanent URL.

**Benefits:**
- No port forwarding required
- Free HTTPS encryption
- Works behind any NAT/firewall
- No dynamic DNS needed

### Option 2: Tailscale (Also Free)

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

Then install Tailscale on your phone and access via the Tailscale IP.

## 📺 Plex Setup

### Install Plex Media Server

```bash
# Add Plex repository
echo deb https://downloads.plex.tv/repo/deb public main | sudo tee /etc/apt/sources.list.d/plexmediaserver.list
curl https://downloads.plex.tv/plex-keys/PlexSign.key | sudo apt-key add -

# Install Plex
sudo apt update
sudo apt install plexmediaserver

# Start Plex
sudo systemctl enable plexmediaserver
sudo systemctl start plexmediaserver
```

### Configure Plex Libraries

1. Open Plex at `http://<your-pi-ip>:32400/web`
2. Add a Movie library pointing to `/mnt/plex/Movies`
3. Add a TV library pointing to `/mnt/plex/TV Shows`
4. Enable "Automatically update my library"

Now when Archive Streamer downloads content, Plex will automatically detect it!

## 📁 Directory Structure

```
/mnt/plex/
├── Movies/          # Downloaded movies go here
├── TV Shows/        # Downloaded TV shows go here
└── Downloads/       # Temporary downloads

~/archive-streamer/
├── backend/
│   └── app.py       # Flask backend server
├── frontend/
│   └── index.html   # Web interface
├── setup.sh         # Main setup script
├── setup-remote-access.sh  # Cloudflare tunnel setup
└── requirements.txt # Python dependencies
```

## 🔧 Configuration

### Environment Variables

Edit the systemd service to change paths:

```bash
sudo systemctl edit archive-streamer
```

Available variables:
- `PLEX_MOVIES_DIR` - Where movies are saved (default: `/mnt/plex/Movies`)
- `PLEX_TV_DIR` - Where TV shows are saved (default: `/mnt/plex/TV Shows`)
- `DOWNLOAD_DIR` - Temporary download location (default: `/mnt/plex/Downloads`)

### Changing the Port

Edit `/etc/systemd/system/archive-streamer.service`:

```ini
ExecStart=/home/pi/archive-streamer/venv/bin/gunicorn --bind 0.0.0.0:8080 --workers 2 app:app
```

Then reload:
```bash
sudo systemctl daemon-reload
sudo systemctl restart archive-streamer
```

## 📱 Mobile Usage

1. Set up remote access (Cloudflare Tunnel recommended)
2. Open your tunnel URL on your phone's browser
3. Search for content and tap "Add to Plex"
4. The download happens on your Pi at home
5. Watch on Plex from anywhere!

## 🛠️ Management Commands

```bash
# Check status
sudo systemctl status archive-streamer

# View logs
journalctl -u archive-streamer -f

# Restart service
sudo systemctl restart archive-streamer

# Stop service
sudo systemctl stop archive-streamer

# Check Cloudflare tunnel
sudo systemctl status cloudflared-tunnel
```

## 🔍 What Content is Available?

Archive.org hosts a massive collection of legally free content:

- **Classic Films** - Pre-1928 films in the public domain
- **Film Noir** - Classic detective and crime dramas
- **Silent Films** - Charlie Chaplin, Buster Keaton, etc.
- **B-Movies** - Cult classics and exploitation films
- **Documentaries** - Educational and historical content
- **Classic TV** - Public domain television shows
- **Cartoons** - Vintage animation
- **Educational Films** - Science, history, and more

All content on Archive.org is either:
- In the public domain
- Creative Commons licensed
- Uploaded with rights holder permission

## ❓ Troubleshooting

### Service won't start

```bash
# Check for errors
journalctl -u archive-streamer -n 50

# Verify Python environment
source ~/archive-streamer/venv/bin/activate
cd ~/archive-streamer/backend
python app.py
```

### USB drive not mounting

```bash
# List block devices
lsblk

# Check fstab entry
cat /etc/fstab

# Mount manually
sudo mount -a
```

### Downloads failing

```bash
# Check disk space
df -h /mnt/plex

# Check permissions
ls -la /mnt/plex/Movies

# Verify write access
touch /mnt/plex/Movies/test && rm /mnt/plex/Movies/test
```

### Remote access not working

```bash
# Check Cloudflare tunnel status
sudo systemctl status cloudflared-tunnel
journalctl -u cloudflared-tunnel -f

# Restart tunnel
sudo systemctl restart cloudflared-tunnel
```

## 🤝 Contributing

Contributions are welcome! Please feel free to submit issues and pull requests.

## 📄 License

MIT License - feel free to use, modify, and distribute.

## 🙏 Acknowledgments

- [Archive.org](https://archive.org) for preserving our cultural heritage
- [Plex](https://plex.tv) for the amazing media server
- [Cloudflare](https://cloudflare.com) for free tunnel access

---

**Enjoy your free, legal streaming platform!** 🎬🍿

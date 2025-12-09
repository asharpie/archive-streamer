#!/usr/bin/env python3
"""
Archive Streamer - A Raspberry Pi media server that searches Archive.org
and downloads public domain content to your Plex library.
"""

import os
import json
import hashlib
import threading
import requests
from pathlib import Path
from datetime import datetime
from flask import Flask, jsonify, request, send_from_directory
from flask_cors import CORS
import urllib.parse

app = Flask(__name__, static_folder='../frontend', static_url_path='')
CORS(app)

# Configuration - adjust these paths for your setup
CONFIG = {
    'PLEX_MOVIES_DIR': os.environ.get('PLEX_MOVIES_DIR', '/mnt/plex/Movies'),
    'PLEX_TV_DIR': os.environ.get('PLEX_TV_DIR', '/mnt/plex/TV Shows'),
    'DOWNLOAD_DIR': os.environ.get('DOWNLOAD_DIR', '/mnt/plex/Downloads'),
    'MAX_RESULTS': 50,
}

# Track active downloads
downloads = {}
downloads_lock = threading.Lock()


class ArchiveOrgClient:
    """Client for interacting with Archive.org's API."""
    
    BASE_URL = "https://archive.org"
    SEARCH_URL = f"{BASE_URL}/advancedsearch.php"
    METADATA_URL = f"{BASE_URL}/metadata"
    DOWNLOAD_URL = f"{BASE_URL}/download"
    
    # Media types we're interested in
    VALID_MEDIA_TYPES = ['movies', 'feature_films', 'short_films', 'silent_films', 
                         'animation_and_cartoons', 'classic_tv', 'opensource_movies']
    
    @classmethod
    def search(cls, query: str, media_type: str = 'movies', page: int = 1) -> dict:
        """
        Search Archive.org for video content.
        Returns deduplicated results based on title.
        """
        # Build the search query - focus on video content
        search_query = f'({query}) AND mediatype:(movies)'
        
        params = {
            'q': search_query,
            'fl[]': ['identifier', 'title', 'description', 'year', 'creator', 
                    'mediatype', 'downloads', 'item_size'],
            'sort[]': 'downloads desc',  # Most popular first
            'rows': CONFIG['MAX_RESULTS'],
            'page': page,
            'output': 'json',
        }
        
        try:
            response = requests.get(cls.SEARCH_URL, params=params, timeout=15)
            response.raise_for_status()
            data = response.json()
            
            # Deduplicate by normalized title
            seen_titles = set()
            unique_results = []
            
            for doc in data.get('response', {}).get('docs', []):
                # Normalize title for deduplication
                title = doc.get('title', '').strip().lower()
                # Create a fuzzy key (remove common suffixes, years, etc.)
                title_key = cls._normalize_title(title)
                
                if title_key and title_key not in seen_titles:
                    seen_titles.add(title_key)
                    unique_results.append({
                        'id': doc.get('identifier'),
                        'title': doc.get('title', 'Unknown Title'),
                        'description': doc.get('description', '')[:500] if doc.get('description') else '',
                        'year': doc.get('year'),
                        'creator': doc.get('creator'),
                        'downloads': doc.get('downloads', 0),
                        'size': doc.get('item_size', 0),
                    })
            
            return {
                'success': True,
                'results': unique_results,
                'total': len(unique_results),
                'query': query,
            }
            
        except requests.RequestException as e:
            return {
                'success': False,
                'error': str(e),
                'results': [],
            }
    
    @classmethod
    def _normalize_title(cls, title: str) -> str:
        """Normalize title for deduplication."""
        import re
        # Remove year patterns like (1950) or [1950]
        title = re.sub(r'[\(\[\{]\d{4}[\)\]\}]', '', title)
        # Remove common suffixes
        title = re.sub(r'\s*(hd|sd|720p|1080p|restored|remastered|colorized).*$', '', title, flags=re.I)
        # Remove special characters and extra spaces
        title = re.sub(r'[^\w\s]', '', title)
        title = ' '.join(title.split())
        return title.strip()
    
    @classmethod
    def get_details(cls, identifier: str) -> dict:
        """Get detailed metadata for a specific item."""
        try:
            response = requests.get(f"{cls.METADATA_URL}/{identifier}", timeout=15)
            response.raise_for_status()
            data = response.json()
            
            metadata = data.get('metadata', {})
            files = data.get('files', [])
            
            # Find the best video file
            video_files = []
            for f in files:
                name = f.get('name', '')
                fmt = f.get('format', '')
                if any(ext in name.lower() for ext in ['.mp4', '.mkv', '.avi', '.mov', '.ogv']):
                    video_files.append({
                        'name': f.get('name'),
                        'size': int(f.get('size', 0)),
                        'format': fmt,
                        'url': f"{cls.DOWNLOAD_URL}/{identifier}/{urllib.parse.quote(f.get('name'))}",
                    })
            
            # Sort by size (prefer larger = better quality usually)
            video_files.sort(key=lambda x: x['size'], reverse=True)
            
            # Get thumbnail
            thumbnail = None
            for f in files:
                if f.get('name', '').endswith(('_itemimage.jpg', '_thumb.jpg', '.jpg')):
                    thumbnail = f"{cls.DOWNLOAD_URL}/{identifier}/{urllib.parse.quote(f.get('name'))}"
                    break
            
            # If no thumbnail found, use Archive.org's default
            if not thumbnail:
                thumbnail = f"https://archive.org/services/img/{identifier}"
            
            return {
                'success': True,
                'id': identifier,
                'title': metadata.get('title', 'Unknown Title'),
                'description': metadata.get('description', ''),
                'year': metadata.get('year') or metadata.get('date', '')[:4] if metadata.get('date') else None,
                'creator': metadata.get('creator'),
                'runtime': metadata.get('runtime'),
                'subject': metadata.get('subject', []),
                'thumbnail': thumbnail,
                'video_files': video_files[:5],  # Top 5 options
                'archive_url': f"{cls.BASE_URL}/details/{identifier}",
            }
            
        except requests.RequestException as e:
            return {
                'success': False,
                'error': str(e),
            }


class Downloader:
    """Handles downloading files with progress tracking."""
    
    @staticmethod
    def download_file(url: str, dest_path: str, download_id: str):
        """Download a file with progress tracking."""
        try:
            with downloads_lock:
                downloads[download_id] = {
                    'status': 'starting',
                    'progress': 0,
                    'speed': 0,
                    'filename': os.path.basename(dest_path),
                    'error': None,
                }
            
            # Create directory if needed
            os.makedirs(os.path.dirname(dest_path), exist_ok=True)
            
            # Start download
            response = requests.get(url, stream=True, timeout=30)
            response.raise_for_status()
            
            total_size = int(response.headers.get('content-length', 0))
            downloaded = 0
            start_time = datetime.now()
            
            with open(dest_path, 'wb') as f:
                for chunk in response.iter_content(chunk_size=8192):
                    if chunk:
                        f.write(chunk)
                        downloaded += len(chunk)
                        
                        # Update progress
                        elapsed = (datetime.now() - start_time).total_seconds()
                        speed = downloaded / elapsed if elapsed > 0 else 0
                        progress = (downloaded / total_size * 100) if total_size > 0 else 0
                        
                        with downloads_lock:
                            if download_id in downloads:
                                downloads[download_id].update({
                                    'status': 'downloading',
                                    'progress': round(progress, 1),
                                    'speed': round(speed / 1024 / 1024, 2),  # MB/s
                                    'downloaded': downloaded,
                                    'total': total_size,
                                })
            
            with downloads_lock:
                downloads[download_id].update({
                    'status': 'complete',
                    'progress': 100,
                })
            
            return True
            
        except Exception as e:
            with downloads_lock:
                if download_id in downloads:
                    downloads[download_id].update({
                        'status': 'error',
                        'error': str(e),
                    })
            return False


# API Routes

@app.route('/')
def index():
    """Serve the frontend."""
    return send_from_directory(app.static_folder, 'index.html')


@app.route('/api/search')
def search():
    """Search Archive.org for content."""
    query = request.args.get('q', '').strip()
    if not query:
        return jsonify({'success': False, 'error': 'Query required'}), 400
    
    page = request.args.get('page', 1, type=int)
    results = ArchiveOrgClient.search(query, page=page)
    return jsonify(results)


@app.route('/api/details/<identifier>')
def details(identifier):
    """Get details for a specific item."""
    result = ArchiveOrgClient.get_details(identifier)
    return jsonify(result)


@app.route('/api/download', methods=['POST'])
def download():
    """Start downloading a file to the Plex library."""
    data = request.json
    if not data:
        return jsonify({'success': False, 'error': 'No data provided'}), 400
    
    identifier = data.get('identifier')
    file_url = data.get('file_url')
    title = data.get('title', 'Unknown')
    year = data.get('year', '')
    
    if not identifier or not file_url:
        return jsonify({'success': False, 'error': 'Missing identifier or file_url'}), 400
    
    # Create a safe filename
    safe_title = "".join(c for c in title if c.isalnum() or c in ' -_').strip()
    if year:
        folder_name = f"{safe_title} ({year})"
    else:
        folder_name = safe_title
    
    # Determine file extension
    file_ext = os.path.splitext(urllib.parse.unquote(file_url.split('/')[-1]))[1] or '.mp4'
    filename = f"{safe_title}{file_ext}"
    
    # Full path in Plex movies directory
    dest_folder = os.path.join(CONFIG['PLEX_MOVIES_DIR'], folder_name)
    dest_path = os.path.join(dest_folder, filename)
    
    # Generate download ID
    download_id = hashlib.md5(f"{identifier}{file_url}".encode()).hexdigest()[:12]
    
    # Check if already downloading
    with downloads_lock:
        if download_id in downloads and downloads[download_id]['status'] == 'downloading':
            return jsonify({
                'success': True,
                'download_id': download_id,
                'message': 'Download already in progress',
            })
    
    # Start download in background thread
    thread = threading.Thread(
        target=Downloader.download_file,
        args=(file_url, dest_path, download_id),
        daemon=True
    )
    thread.start()
    
    return jsonify({
        'success': True,
        'download_id': download_id,
        'message': f'Download started: {filename}',
        'destination': dest_path,
    })


@app.route('/api/download/status/<download_id>')
def download_status(download_id):
    """Get the status of a download."""
    with downloads_lock:
        if download_id in downloads:
            return jsonify({
                'success': True,
                **downloads[download_id]
            })
    
    return jsonify({
        'success': False,
        'error': 'Download not found',
    }), 404


@app.route('/api/downloads')
def list_downloads():
    """List all downloads."""
    with downloads_lock:
        return jsonify({
            'success': True,
            'downloads': dict(downloads),
        })


@app.route('/api/config')
def get_config():
    """Get current configuration (for debugging)."""
    return jsonify({
        'plex_movies_dir': CONFIG['PLEX_MOVIES_DIR'],
        'plex_tv_dir': CONFIG['PLEX_TV_DIR'],
    })


if __name__ == '__main__':
    # Ensure directories exist
    os.makedirs(CONFIG['PLEX_MOVIES_DIR'], exist_ok=True)
    os.makedirs(CONFIG['PLEX_TV_DIR'], exist_ok=True)
    
    print("🎬 Archive Streamer starting...")
    print(f"📁 Plex Movies: {CONFIG['PLEX_MOVIES_DIR']}")
    print(f"📁 Plex TV: {CONFIG['PLEX_TV_DIR']}")
    
    app.run(host='0.0.0.0', port=5000, debug=False)

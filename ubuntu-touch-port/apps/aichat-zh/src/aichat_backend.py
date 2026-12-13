'''
 Copyright (C) 2025  Jack MacDougal

 This program is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation; version 3.

 aichat is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.

 You should have received a copy of the GNU General Public License
  along with this program.  If not, see <http://www.gnu.org/licenses/>.
'''

import subprocess
import json
import os
import tempfile
import time
import sys
import glob
import shutil
import re
from datetime import datetime
import html
import logging


class _LazyYaml:
    """Lazily import PyYAML on first use.

    Importing PyYAML is one of the largest fixed costs at module load, yet it
    is not needed to display the current model/role/agent in the header on
    startup. Deferring the import until a function actually parses YAML lets
    module import (and the first header paint) complete much sooner.
    """
    _mod = None

    def __getattr__(self, name):
        if _LazyYaml._mod is None:
            import yaml as _yaml
            _LazyYaml._mod = _yaml
        return getattr(_LazyYaml._mod, name)


yaml = _LazyYaml()

# Set up logging to file for debugging.
# Default level is WARNING to keep the startup/hot paths cheap; set the
# AICHAT_DEBUG=1 environment variable to restore verbose DEBUG logging.
try:
    # Use the same directory as app config - has write permissions
    log_dir = os.path.expanduser('~/.local/share/aichat')
    os.makedirs(log_dir, exist_ok=True)
    log_file = os.path.join(log_dir, 'aichat_debug.log')
    _log_level = logging.DEBUG if os.environ.get('AICHAT_DEBUG') else logging.WARNING
    logging.basicConfig(
        filename=log_file,
        level=_log_level,
        format='%(asctime)s - %(levelname)s - %(message)s',
        filemode='a'
    )
    logging.info("=== AIChat Backend Starting ===")
except:
    pass  # Fallback if logging setup fails

# Session configuration - stores current model/role selection (separate from config.yaml)
session_config = {
    'selected_model': None,  # Will be set from available models
    'selected_client': None,
    'selected_role': None,
    'selected_agent': None,
    'streamResponse': True
}

# Cached aichat configuration (read-only)
cached_aichat_config = {}

# Bumping this triggers a one-time re-provisioning of the functions directory
# (script copies, tool deploy, functions.json regeneration) on next launch.
# Keep in sync with the app version in manifest.json.in when bundled scripts/tools change.
BOOTSTRAP_VERSION = "1.0.6"

# App-specific configuration
app_config = {
    'firstRun': True
}

# Chat history storage (legacy - now using aichat sessions)
chat_history = []

def update_session_config(new_config):
    """Update the session configuration (not config.yaml)"""
    global session_config
    session_config.update(new_config)
    return True

def process_markdown_to_html(markdown_text):
    """
    Convert markdown text to HTML with comprehensive support for:
    - Headers (# ## ###)
    - Bold (**text** or __text__)
    - Italic (*text* or _text_)
    - Code blocks (```language and ```)
    - Inline code (`code`)
    - Links ([text](url))
    - Lists (- item, * item, 1. item)
    - Blockquotes (> text)
    - Strikethrough (~~text~~)
    - Line breaks
    """
    if not markdown_text:
        return ""
    
    # Escape HTML entities first
    text = html.escape(markdown_text)
    
    # Process code blocks first (to avoid processing markdown inside them)
    # Multi-line code blocks with language
    text = re.sub(r'```(\w+)?\n(.*?)\n```', 
                  lambda m: f'<pre style="background-color: #f5f5f5; padding: 10px; border-radius: 5px; font-family: monospace; overflow-x: auto;"><code>{m.group(2)}</code></pre>', 
                  text, flags=re.DOTALL)
    
    # Process markdown tables before line-by-line processing
    # Tables have format:
    # | Header 1 | Header 2 |
    # |----------|----------|
    # | Cell 1   | Cell 2   |
    def process_table(match):
        table_text = match.group(0)
        lines = [line.strip() for line in table_text.strip().split('\n') if line.strip()]
        
        if len(lines) < 2:
            return table_text  # Not a valid table
        
        # Check if second line is a separator line
        separator_line = lines[1]
        if not re.match(r'^\|?[\s\-:|]+\|?$', separator_line):
            return table_text  # Not a valid table
        
        # Build HTML table
        html_parts = ['<table style="border-collapse: collapse; margin: 10px 0; width: 100%; border: 1px solid #ddd;">']
        
        # Process header row (first line)
        header_cells = [cell.strip() for cell in lines[0].split('|') if cell.strip()]
        if header_cells:
            html_parts.append('<thead><tr>')
            for cell in header_cells:
                html_parts.append(f'<th style="border: 1px solid #ddd; padding: 8px; background-color: #f5f5f5; text-align: left; font-weight: bold;">{cell}</th>')
            html_parts.append('</tr></thead>')
        
        # Process data rows (skip separator line at index 1)
        if len(lines) > 2:
            html_parts.append('<tbody>')
            for line in lines[2:]:
                data_cells = [cell.strip() for cell in line.split('|') if cell.strip()]
                if data_cells:
                    html_parts.append('<tr>')
                    for cell in data_cells:
                        html_parts.append(f'<td style="border: 1px solid #ddd; padding: 8px;">{cell}</td>')
                    html_parts.append('</tr>')
            html_parts.append('</tbody>')
        
        html_parts.append('</table>')
        return ''.join(html_parts)
    
    # Match tables: lines starting with | and containing |
    text = re.sub(r'(?:^|\n)(\|[^\n]+\|\n(?:\|[\s\-:|]+\|\n)?(?:\|[^\n]+\|\n?)+)', 
                  process_table, text, flags=re.MULTILINE)
    
    # Single-line code blocks
    text = re.sub(r'```(.*?)```', 
                  r'<pre style="background-color: #f5f5f5; padding: 10px; border-radius: 5px; font-family: monospace;"><code>\1</code></pre>', 
                  text)
    
    # Inline code
    text = re.sub(r'`([^`]+)`', 
                  r'<code style="background-color: #f5f5f5; padding: 2px 4px; border-radius: 3px; font-family: monospace;">\1</code>', 
                  text)
    
    # Process content line by line for better control
    lines = text.split('\n')
    processed_lines = []
    in_ul = False
    in_ol = False
    in_blockquote = False
    blockquote_content = []
    
    for line in lines:
        line_stripped = line.strip()
        
        # Skip lines that are already HTML elements (like pre blocks)
        if line_stripped.startswith('<pre') or line_stripped.startswith('</pre') or '<code>' in line:
            # Close any open elements before adding HTML
            if in_blockquote:
                blockquote_html = '<blockquote style="border-left: 4px solid #ddd; margin: 10px 0; padding: 5px 15px; background-color: #f9f9f9;">' + '<br>'.join(blockquote_content) + '</blockquote>'
                processed_lines.append(blockquote_html)
                in_blockquote = False
                blockquote_content = []
            if in_ul:
                processed_lines.append('</ul>')
                in_ul = False
            if in_ol:
                processed_lines.append('</ol>')
                in_ol = False
            processed_lines.append(line)
            continue
        
        # Handle blockquotes
        if line.startswith('> '):
            if not in_blockquote:
                # Close any open lists
                if in_ul:
                    processed_lines.append('</ul>')
                    in_ul = False
                if in_ol:
                    processed_lines.append('</ol>')
                    in_ol = False
                in_blockquote = True
                blockquote_content = []
            blockquote_content.append(line[2:])  # Remove "> "
            continue
        else:
            # Close blockquote if we were in one
            if in_blockquote:
                blockquote_html = '<blockquote style="border-left: 4px solid #ddd; margin: 10px 0; padding: 5px 15px; background-color: #f9f9f9;">' + '<br>'.join(blockquote_content) + '</blockquote>'
                processed_lines.append(blockquote_html)
                in_blockquote = False
                blockquote_content = []
        
        # Handle unordered lists
        if re.match(r'^[\s]*[-*+] ', line):
            if not in_ul:
                if in_ol:
                    processed_lines.append('</ol>')
                    in_ol = False
                processed_lines.append('<ul style="margin: 5px 0; padding-left: 20px;">')
                in_ul = True
            item_text = re.sub(r'^[\s]*[-*+] ', '', line)
            processed_lines.append(f'<li>{item_text}</li>')
        # Handle ordered lists
        elif re.match(r'^[\s]*\d+\. ', line):
            if not in_ol:
                if in_ul:
                    processed_lines.append('</ul>')
                    in_ul = False
                processed_lines.append('<ol style="margin: 5px 0; padding-left: 20px;">')
                in_ol = True
            item_text = re.sub(r'^[\s]*\d+\. ', '', line)
            processed_lines.append(f'<li>{item_text}</li>')
        else:
            # Close any open lists
            if in_ul:
                processed_lines.append('</ul>')
                in_ul = False
            if in_ol:
                processed_lines.append('</ol>')
                in_ol = False
            processed_lines.append(line)
    
    # Close any remaining open elements
    if in_ul:
        processed_lines.append('</ul>')
    if in_ol:
        processed_lines.append('</ol>')
    if in_blockquote:
        blockquote_html = '<blockquote style="border-left: 4px solid #ddd; margin: 10px 0; padding: 5px 15px; background-color: #f9f9f9;">' + '<br>'.join(blockquote_content) + '</blockquote>'
        processed_lines.append(blockquote_html)
    
    text = '\n'.join(processed_lines)
    
    # Headers (process after lists to avoid conflicts)
    text = re.sub(r'^### (.*?)$', r'<h3 style="margin: 10px 0 5px 0;">\1</h3>', text, flags=re.MULTILINE)
    text = re.sub(r'^## (.*?)$', r'<h2 style="margin: 12px 0 6px 0;">\1</h2>', text, flags=re.MULTILINE)
    text = re.sub(r'^# (.*?)$', r'<h1 style="margin: 15px 0 8px 0;">\1</h1>', text, flags=re.MULTILINE)
    
    # Bold text
    text = re.sub(r'\*\*(.*?)\*\*', r'<strong>\1</strong>', text)
    text = re.sub(r'__(.*?)__', r'<strong>\1</strong>', text)
    
    # Italic text (be careful not to conflict with bold)
    text = re.sub(r'(?<!\*)\*([^*]+)\*(?!\*)', r'<em>\1</em>', text)
    text = re.sub(r'(?<!_)_([^_]+)_(?!_)', r'<em>\1</em>', text)
    
    # Strikethrough
    text = re.sub(r'~~(.*?)~~', r'<del>\1</del>', text)
    
    # Links
    text = re.sub(r'\[([^\]]+)\]\(([^)]+)\)', r'<a href="\2" style="color: #0066cc; text-decoration: underline;">\1</a>', text)
    
    # Auto-link URLs
    text = re.sub(r'(?<!href=")(?<!src=")(https?://[^\s<>"]+)', r'<a href="\1" style="color: #0066cc; text-decoration: underline;">\1</a>', text)
    
    # Convert line breaks to proper HTML, preserving structure
    # Split by HTML blocks to avoid adding br inside them
    parts = re.split(r'(<(?:pre|blockquote|ul|ol|h[1-6])[^>]*>.*?</(?:pre|blockquote|ul|ol|h[1-6])>)', text, flags=re.DOTALL)
    
    result_parts = []
    for i, part in enumerate(parts):
        if re.match(r'<(?:pre|blockquote|ul|ol|h[1-6])', part):
            # This is an HTML block, keep as-is
            result_parts.append(part)
        else:
            # This is regular text, process line breaks
            if part.strip():
                # Split into paragraphs on double newlines
                paragraphs = re.split(r'\n\s*\n', part.strip())
                processed_paragraphs = []
                for para in paragraphs:
                    if para.strip():
                        # Convert single newlines to <br>
                        para = re.sub(r'\n', '<br>', para.strip())
                        processed_paragraphs.append(f'<p style="margin: 8px 0;">{para}</p>')
                result_parts.append(''.join(processed_paragraphs))
    
    text = ''.join(result_parts)
    
    # Clean up any malformed HTML
    text = re.sub(r'</p><p[^>]*>', '</p><p style="margin: 8px 0;">', text)
    text = re.sub(r'<p[^>]*></p>', '', text)  # Remove empty paragraphs
    
    return text

def ensure_config_example():
    """Copy config.yaml.example to user's config directory if no config exists"""
    try:
        home_dir = os.path.expanduser('~')
        config_dir = os.path.join(home_dir, '.config', 'aichat')
        config_file = os.path.join(config_dir, 'config.yaml')
        example_file = os.path.join(config_dir, 'config.yaml.example')
        
        # Create config directory if it doesn't exist
        os.makedirs(config_dir, exist_ok=True)
        
        # Find the bundled example file
        app_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        bundled_example = os.path.join(app_dir, 'config.yaml.example')
        
        # Copy example file to user's config directory only if it doesn't exist there
        # This prevents overwriting user modifications to the example file
        if os.path.exists(bundled_example) and not os.path.exists(example_file):
            import shutil
            shutil.copy2(bundled_example, example_file)
            
        # Also copy example to actual config.yaml if no config exists yet
        # This saves the user from having to manually copy the file
        if os.path.exists(example_file) and not os.path.exists(config_file):
            import shutil
            shutil.copy2(example_file, config_file)
            
    except Exception as e:
        # Silently fail - not critical for app operation
        pass

def read_aichat_config():
    """Read aichat's config.yaml (read-only) and parse available models"""
    global cached_aichat_config
    
    # Ensure example config is available
    ensure_config_example()
    
    try:
        home_dir = os.path.expanduser('~')
        config_file = os.path.join(home_dir, '.config', 'aichat', 'config.yaml')
        
        if os.path.exists(config_file):
            with open(config_file, 'r') as f:
                content = f.read()
            
            cached_aichat_config = {
                'config_file': config_file,
                'content': content,
                'clients': parse_clients_and_models(content),
                'client_types': parse_client_types(content),
                'models': parse_available_models(content),
                'current_model': parse_current_model(content)
            }
        else:
            cached_aichat_config = {
                'config_file': None,
                'content': '',
                'clients': {},
                'client_types': {},
                'models': [],
                'current_model': None
            }
                    
    except Exception as e:
        cached_aichat_config = {
            'config_file': None,
            'content': '',
            'clients': {},
            'client_types': {},
            'models': [],
            'current_model': None
        }
    
    return cached_aichat_config.copy()

def parse_clients_and_models(config_content):
    """Parse clients and their models from aichat config content"""
    clients = {}
    
    try:
        lines = config_content.split('\n')
        current_client = None
        current_client_type = None
        in_clients_section = False
        in_models_section = False
        indent_level = 0
        
        for line in lines:
            line_stripped = line.strip()
            original_line = line
            
            # Track if we're in the clients section
            if line_stripped == 'clients:':
                in_clients_section = True
                continue
            
            # Exit clients section when we hit a new top-level key
            if in_clients_section and line_stripped and not line.startswith(' ') and not line.startswith('-'):
                in_clients_section = False
                current_client = None
                in_models_section = False
                continue
            
            if not in_clients_section:
                continue
            
            # Detect new client (starts with - type: or - name:)
            if line_stripped.startswith('- type:') or (line_stripped.startswith('- ') and 'type:' in line_stripped):
                current_client = None
                current_client_type = None
                in_models_section = False
                
                if 'type:' in line_stripped:
                    client_type = line_stripped.split('type:')[1].strip()
                    current_client_type = client_type
            
            # Get client name (preferred over type)
            if line_stripped.startswith('name:') and current_client_type:
                client_name = line_stripped.split('name:')[1].strip()
                if client_name:
                    current_client = client_name
                    if client_name not in clients:
                        clients[client_name] = []
            
            # Use client type as fallback if no name found
            elif current_client_type and not current_client:
                current_client = current_client_type
                if current_client not in clients:
                    clients[current_client] = []
            
            # Look for models sections within current client
            if line_stripped == 'models:' and current_client:
                in_models_section = True
                continue
            
            # Exit models section when indentation decreases or we hit a new client
            if in_models_section:
                if line_stripped.startswith('- type:') or (line_stripped and not line.startswith(' ') and not line.startswith('-')):
                    in_models_section = False
                    continue
            
            # Parse model names within current client
            if in_models_section and current_client and line_stripped.startswith('- name:'):
                model_name = line_stripped.split('- name:')[1].strip()
                if model_name and model_name not in clients[current_client]:
                    # For aichat compatibility, prefix model names with client name
                    # Use the client name (e.g., 'ollama', 'perplexity') if available,
                    # otherwise fall back to client type (e.g., 'claude', 'openai')
                    prefix = current_client if current_client else current_client_type
                    full_model_name = f"{prefix}:{model_name}"
                    
                    clients[current_client].append(full_model_name)
                    
    except Exception as e:
        pass  # Handle parsing errors silently
    
    return clients

def parse_client_types(config_content):
    """Parse client name/identifier -> provider type mapping from config content"""
    client_types = {}
    try:
        lines = config_content.split('\n')
        current_client_type = None
        current_client_name = None
        in_clients_section = False
        
        for line in lines:
            line_stripped = line.strip()
            
            if line_stripped == 'clients:':
                in_clients_section = True
                continue
            
            if in_clients_section and line_stripped and not line.startswith(' ') and not line.startswith('-'):
                in_clients_section = False
                continue
            
            if not in_clients_section:
                continue
            
            if line_stripped.startswith('- type:') or (line_stripped.startswith('- ') and 'type:' in line_stripped):
                current_client_type = line_stripped.split('type:')[1].strip() if 'type:' in line_stripped else None
                current_client_name = None
                # Register type as fallback identifier
                if current_client_type:
                    client_types[current_client_type] = current_client_type
            
            if line_stripped.startswith('name:') and current_client_type:
                name = line_stripped.split('name:')[1].strip()
                if name:
                    current_client_name = name
                    client_types[name] = current_client_type
    except Exception:
        pass
    return client_types


def parse_available_models(config_content):
    """Parse available models from aichat config content (legacy function)"""
    clients = parse_clients_and_models(config_content)
    models = []
    for client_models in clients.values():
        models.extend(client_models)
    return models

def parse_current_model(config_content):
    """Parse the currently configured model from aichat config"""
    try:
        lines = config_content.split('\n')
        for line in lines:
            line = line.strip()
            if line.startswith('model:'):
                return line.split('model:')[1].strip()
    except Exception as e:
        pass  # Handle parsing errors silently
    
    return None

def get_config():
    """Get current session configuration combined with aichat info"""
    try:
        aichat_config = read_aichat_config()
        
        # Always reload session config to get latest persisted values
        read_session_config_file()
        
        # Priority order for model selection:
        # 1. Current session selection (if any)
        # 2. Persisted model from previous session (loaded at startup)
        # 3. Default model from config.yaml
        selected_model = session_config.get('selected_model')
        if not selected_model:
            # No model selected in current session, use config.yaml default
            selected_model = aichat_config.get('current_model')
            if selected_model:
                session_config['selected_model'] = selected_model
        
        selected_role = session_config.get('selected_role')

        result = {
            'selected_model': selected_model,
            'selected_client': session_config.get('selected_client'),
            'selected_role': selected_role,
            'selected_agent': session_config.get('selected_agent'),
            'available_clients': aichat_config.get('clients', {}),
            'client_types': aichat_config.get('client_types', {}),
            'available_models': aichat_config.get('models', []),
            'current_aichat_model': aichat_config.get('current_model'),
            'streamResponse': session_config.get('streamResponse', True)
        }

        return result
    except Exception as e:
        logging.error(f"Error in get_config(): {e}")
        raise

def shorten_model_name(name):
    """Smart-shorten a model id for compact display (e.g. the chat header).

    Strips the provider prefix from a full id ('ollama:zephyr' -> 'zephyr'),
    a trailing 8-digit date stamp ('claude-sonnet-4-20250514' ->
    'claude-sonnet-4') and a trailing ':latest' tag.
    """
    if not name:
        return name
    n = name
    if ':' in n.split('/')[0]:
        # full id with provider prefix: drop 'client:' (model names can
        # themselves contain ':', e.g. 'ollama:llama3.3:70b')
        n = n.split(':', 1)[1]
    n = re.sub(r'-\d{8}$', '', n)
    n = re.sub(r':latest$', '', n)
    return n


def shorten_display_name(name, max_len=16):
    """Smart-shorten an assistant/display name: keep if short enough,
    otherwise truncate at a word boundary with an ellipsis."""
    name = (name or '').strip()
    if len(name) <= max_len:
        return name
    cut = name[:max_len]
    if ' ' in cut:
        cut = cut.rsplit(' ', 1)[0]
    return cut.rstrip() + '…'


def _model_short_name_from_config(selected_model):
    """Cheap targeted scan of config.yaml for a model entry's short_name.

    Avoids a full YAML parse on the header path; falls back to the
    shortening heuristic on any mismatch.
    """
    try:
        bare = selected_model.split(':', 1)[1] if ':' in selected_model else selected_model
        home_dir = os.path.expanduser('~')
        config_file = os.path.join(home_dir, '.config', 'aichat', 'config.yaml')
        if not os.path.exists(config_file):
            return None
        with open(config_file, 'r') as f:
            content = f.read()
        # Find '- name: <bare>' and scan its entry block for short_name
        pattern = (r'-\s+name:\s*["\']?' + re.escape(bare) + r'["\']?\s*\n'
                   r'((?:(?!-\s+name:).)*?)'
                   r'short_name:\s*(?:"([^"]*)"|\'([^\']*)\'|(\S+))')
        m = re.search(pattern, content, re.DOTALL)
        if m:
            short = m.group(2) or m.group(3) or m.group(4)
            if short:
                return short
    except Exception:
        pass
    return None


def get_current_context():
    """Lightweight header lookup: current model/role/agent only.

    Used by the QML header on startup to display the selected model/role/agent
    as fast as possible. Unlike get_config(), this does NOT read or parse
    config.yaml and does not build the full client/model maps - the selected
    values are already loaded into session_config from the small .conf file at
    import time. This keeps the first header paint off the expensive path.
    """
    try:
        selected_model = session_config.get('selected_model')

        # Cheap fallback: if no model has ever been selected, read just the
        # default `model:` line from config.yaml (no full parse / maps).
        if not selected_model:
            try:
                home_dir = os.path.expanduser('~')
                config_file = os.path.join(home_dir, '.config', 'aichat', 'config.yaml')
                if os.path.exists(config_file):
                    with open(config_file, 'r') as f:
                        content = f.read()
                    selected_model = parse_current_model(content)
                    if selected_model:
                        session_config['selected_model'] = selected_model
            except Exception:
                pass

        selected_role = session_config.get('selected_role')

        # If a role is active, cheaply check whether it pins a model by
        # reading only that role's file (no full roles-dir scan).
        selected_role_model = None
        selected_role_short = None
        if selected_role:
            try:
                role_path = os.path.join(get_roles_dir(), f"{selected_role}.md")
                if os.path.exists(role_path):
                    with open(role_path, 'r') as f:
                        role_content = f.read()
                    if role_content.startswith('---'):
                        parts = role_content.split('---', 2)
                        if len(parts) >= 3:
                            meta = yaml.safe_load(parts[1]) or {}
                            selected_role_model = meta.get('model')
                            selected_role_short = meta.get('short_name')
            except Exception:
                pass

        selected_agent = session_config.get('selected_agent')
        selected_agent_short = None
        if selected_agent:
            try:
                agent_cfg = os.path.join(os.path.expanduser('~'), '.config',
                                         'aichat', 'agents', selected_agent,
                                         'config.yaml')
                if os.path.exists(agent_cfg):
                    with open(agent_cfg, 'r') as f:
                        selected_agent_short = (yaml.safe_load(f) or {}).get('short_name')
            except Exception:
                pass

        # Short display names: explicit short_name wins, else heuristic
        if selected_model:
            selected_model_short = (_model_short_name_from_config(selected_model)
                                    or shorten_model_name(selected_model))
        else:
            selected_model_short = None
        if selected_role and not selected_role_short:
            selected_role_short = shorten_display_name(selected_role)
        if selected_agent and not selected_agent_short:
            selected_agent_short = shorten_display_name(selected_agent)

        return {
            'selected_model': selected_model,
            'selected_model_short': selected_model_short,
            'selected_role': selected_role,
            'selected_role_model': selected_role_model,
            'selected_role_short': selected_role_short,
            'selected_agent': selected_agent,
            'selected_agent_short': selected_agent_short,
        }
    except Exception as e:
        logging.error(f"Error in get_current_context(): {e}")
        return {
            'selected_model': None,
            'selected_model_short': None,
            'selected_role': None,
            'selected_role_model': None,
            'selected_role_short': None,
            'selected_agent': None,
            'selected_agent_short': None,
        }

def sync_settings(settings_config):
    """Update session settings and persist to file"""
    global session_config
    try:
        logging.info(f"sync_settings() called with: {settings_config}")
        
        # Only update session config - never modify config.yaml
        if 'selected_model' in settings_config:
            session_config['selected_model'] = settings_config['selected_model']
            logging.info(f"Updated selected_model to: {settings_config['selected_model']}")
        if 'selected_client' in settings_config:
            session_config['selected_client'] = settings_config['selected_client']
            logging.info(f"Updated selected_client to: {settings_config['selected_client']}")
        if 'streamResponse' in settings_config:
            session_config['streamResponse'] = settings_config['streamResponse']
            logging.info(f"Updated streamResponse to: {settings_config['streamResponse']}")
        
        # Persist session config to file
        write_session_config_file()
        
        logging.info("sync_settings() completed successfully")
        return {'success': True, 'message': 'Session settings updated successfully'}
    except Exception as e:
        logging.error(f"Error in sync_settings(): {e}")
        return {'success': False, 'message': f'Error updating settings: {e}'}

# Removed write_config_file() - app no longer writes to config.yaml

def _prepare_file_paths(files):
    """Copy Content Hub files to a stable app-local directory and return local paths.

    Content Hub delivers files into a temporary hub-managed directory that may be
    cleaned up at any time.  We copy each file into
    ``~/.local/share/aichat/uploads/`` so that ``aichat`` can read them reliably.
    """
    if not files:
        return []

    uploads_dir = os.path.join(os.path.expanduser('~/.local/share/aichat'), 'uploads')
    os.makedirs(uploads_dir, exist_ok=True)

    local_paths = []
    for url in files:
        path = url
        # Strip file:// prefix if present
        if path.startswith('file://'):
            path = path[7:]

        if not os.path.isfile(path):
            logging.warning(f"_prepare_file_paths: skipping non-existent file: {path}")
            continue

        dest = os.path.join(uploads_dir, os.path.basename(path))
        try:
            shutil.copy2(path, dest)
            local_paths.append(dest)
            logging.info(f"_prepare_file_paths: copied {path} -> {dest}")
        except Exception as e:
            logging.error(f"_prepare_file_paths: failed to copy {path}: {e}")

    return local_paths


def _parse_tool_calls_from_session(session_name):
    """Parse the session YAML for tool calls in the most recent exchange.

    Walks backwards from the end of the messages list until it reaches the
    last user message, collecting any tool call function names found in
    assistant messages (via tool_calls field) along the way.
    """
    tool_calls = []
    try:
        sessions_dir = get_aichat_sessions_dir()
        session_file = os.path.join(sessions_dir, f"{session_name}.yaml")
        if not os.path.exists(session_file):
            return tool_calls

        with open(session_file, 'r') as f:
            session_data = yaml.safe_load(f)
        if not session_data:
            return tool_calls

        messages = session_data.get('messages', [])
        for msg in reversed(messages):
            if not isinstance(msg, dict):
                continue
            role = msg.get('role', '')
            # Stop when we reach the last user message
            if role == 'user':
                break
            # Check for tool_calls field in assistant messages
            if role == 'assistant':
                for tc in msg.get('tool_calls', []):
                    func = tc.get('function', {}) if isinstance(tc, dict) else {}
                    name = func.get('name', '')
                    if name and name not in tool_calls:
                        tool_calls.append(name)
    except Exception as e:
        logging.warning(f"_parse_tool_calls_from_session error: {e}")
    return tool_calls


def send_message(message, files=None):
    """Send a message to the AI and get response using aichat sessions.

    Priority: agent > role > model. When a role or agent is selected it is
    passed via -r/--agent; the app-selected model is still passed via -m
    unless the role pins a model (front matter) or the agent overrides one
    (see _resolve_command_model), so the user's model choice always applies.

    ``files`` is an optional list of file URL strings (file://...) received via
    Content Hub.  Each file is copied to a stable local path and passed to
    ``aichat`` with the ``-f`` flag.
    """
    # Send message to AI
    
    try:
        # First check if aichat is installed
        if not check_aichat_installed():
            return "错误：未找到 aichat 命令，请先安装 aichat：\n" + \
                   "1. 安装 Rust：curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh\n" + \
                   "2. 安装 aichat：cargo install aichat\n" + \
                   "或从以下地址下载：https://github.com/sigoden/aichat/releases"
        
        # Create a unique session name for this conversation
        session_name = f"aichat_app_{int(time.time())}"
        
        # Use aichat command line tool with session
        aichat_path = get_aichat_path()
        selected_role = session_config.get('selected_role')
        selected_model = session_config.get('selected_model')
        selected_agent = session_config.get('selected_agent')
        
        cmd = [aichat_path, '--no-stream', '--save-session', '-s', session_name]
        
        # Priority: agent > role > model
        if selected_agent:
            cmd.extend(['--agent', selected_agent])
        elif selected_role:
            cmd.extend(['-r', selected_role])
        
        # Pass the app-selected model explicitly unless the role pins a model
        # or the agent overrides one.
        effective_model = _resolve_command_model(selected_agent, selected_role, selected_model)
        if effective_model:
            cmd.extend(['-m', effective_model])
        
        # Attach files via -f flags
        local_files = _prepare_file_paths(files or [])
        for fpath in local_files:
            cmd.extend(['-f', fpath])
        
        cmd.append(message)
        
        # Set environment variables for aichat
        env = os.environ.copy()
        env['AICHAT_FUNCTIONS_DIR'] = get_functions_dir()
        
        # Enable tools only when an agent is selected with configured tools
        if selected_agent:
            agent_tools = _get_agent_tools_env(selected_agent)
            if agent_tools:
                env['AICHAT_USE_TOOLS'] = agent_tools
        
        # Run aichat command
        result = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            env=env,
            timeout=120
        )
        
        # Command executed
        
        if result.returncode == 0:
            response = result.stdout.strip()
            # Extract metadata: tool calls and model used
            tool_calls = _parse_tool_calls_from_session(session_name)
            model_used = session_config.get('selected_model', '')
            # Return raw markdown for Qt to render natively
            # Return both response and session ID for frontend to track
            return {
                'response': response,
                'session_id': session_name,
                'tool_calls': tool_calls,
                'model_used': model_used
            }
        else:
            error_msg = result.stderr.strip() if result.stderr else "未知错误"
            if len(error_msg) > 1000:
                error_msg = error_msg[:1000] + "…"
            hint = ""
            if re.search(r'unsupported\s*(parameter|param)|does not support.*temperature|temperature.*not\s+(supported|permitted|allowed)', error_msg, re.IGNORECASE):
                hint = ("\n\n提示：该模型可能不支持 temperature 之类的采样参数。"
                        "请打开 设置 → 连接 → 该模型，取消勾选「支持温度参数」。")
            # Include more debugging info (truncated, and with any credential
            # lines stripped, since provider error bodies can echo headers)
            def _sanitize(text):
                text = text or ""
                lines = [l for l in text.splitlines()
                         if not re.search(r'authorization|x-api-key|api[_-]?key', l, re.IGNORECASE)]
                text = "\n".join(lines)
                return text[:1000] + "…" if len(text) > 1000 else text
            debug_info = f"Command: {' '.join(cmd)}\nReturn code: {result.returncode}\nStdout: {_sanitize(result.stdout)}\nStderr: {_sanitize(result.stderr)}"
            return f"错误：{error_msg}{hint}\n\n调试信息：\n{debug_info}"
            
    except subprocess.TimeoutExpired:
        return "错误：请求超时"
    except FileNotFoundError:
        return "错误：未找到 aichat 命令，请先安装 aichat。"
    except Exception as e:
        return f"错误：{str(e)}"

def get_aichat_path():
    """Get path to aichat binary (bundled or system)"""
    import os
    
    # First try bundled binary
    script_dir = os.path.dirname(os.path.abspath(__file__))
    bundled_path = os.path.join(script_dir, '..', 'bin', 'aichat')
    
    # Normalize the path to resolve .. properly
    bundled_path = os.path.normpath(bundled_path)
    
    # Check if bundled aichat exists
    if os.path.exists(bundled_path) and os.access(bundled_path, os.X_OK):
        return bundled_path
    
    # Fall back to system aichat
    try:
        result = subprocess.run(['which', 'aichat'], capture_output=True, text=True)
        if result.returncode == 0:
            return result.stdout.strip()
    except:
        pass
    
    return None

def check_aichat_installed():
    """Check if aichat command is available"""
    return get_aichat_path() is not None

def test_connection(test_model):
    """Test connection with given model from config.yaml"""
    
    try:
        # First check if aichat is installed
        aichat_path = get_aichat_path()
        # Check aichat path
        
        if not check_aichat_installed():
            # aichat not found
            return {
                'success': False, 
                'error': 'aichat command not found. Please ensure aichat binary for your arch is included in the click:\n' +
                        '1. Install Rust: curl --proto \'=https\' --tlsv1.2 -sSf https://sh.rustup.rs | sh\n' +
                        '2. Install aichat: cargo install aichat\n' +
                        'Or download from: https://github.com/sigoden/aichat/releases'
            }
        
        # Test with the specified model
        aichat_path = get_aichat_path()
        cmd = [aichat_path, '--no-stream', 'Hello']
        
        env = os.environ.copy()
        env['AICHAT_FUNCTIONS_DIR'] = get_functions_dir()
        # Testing model connection
        
        # Set the model to test
        if test_model:
            env['AICHAT_MODEL'] = test_model
            # Testing specific model
            pass
        else:
            # Using default model
            pass
        
        # Running test command
        
        result = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            env=env,
            timeout=30
        )
        
        # Test completed
        
        if result.returncode == 0:
            return {'success': True, 'message': 'Connection successful'}
        else:
            error_msg = result.stderr.strip() if result.stderr else "未知错误"
            return {'success': False, 'error': error_msg}
            
    except subprocess.TimeoutExpired:
        return {'success': False, 'error': 'Connection timeout'}
    except FileNotFoundError:
        return {'success': False, 'error': 'aichat command not found'}
    except Exception as e:
        return {'success': False, 'error': str(e)}

def get_aichat_sessions_dir():
    """Get the aichat sessions directory path"""
    home_dir = os.path.expanduser('~')
    return os.path.join(home_dir, '.config', 'aichat', 'sessions')


def get_roles_dir():
    """Get the aichat roles directory path and ensure it exists.

    Respects AICHAT_ROLES_DIR if set; otherwise uses the standard
    `~/.config/aichat/roles` directory.
    """
    # Environment override wins if present
    roles_dir = os.environ.get('AICHAT_ROLES_DIR')
    if not roles_dir:
        home_dir = os.path.expanduser('~')
        roles_dir = os.path.join(home_dir, '.config', 'aichat', 'roles')

    try:
        os.makedirs(roles_dir, exist_ok=True)
    except Exception:
        # If we cannot create the directory, we still return the path and
        # let callers handle errors when reading/writing.
        pass

    return roles_dir


def list_roles():
    """List available roles from the roles directory.

    Parses YAML front matter from each `*.md` file and returns a list of
    dicts with basic metadata suitable for use by the QML UI.
    """
    roles = []
    roles_dir = get_roles_dir()

    if not os.path.isdir(roles_dir):
        return roles

    for path in glob.glob(os.path.join(roles_dir, '*.md')):
        try:
            with open(path, 'r') as f:
                content = f.read()

            name = os.path.splitext(os.path.basename(path))[0]
            meta = {}
            prompt = ''

            # Parse YAML front matter between --- lines
            if content.startswith('---'):
                parts = content.split('---', 2)
                if len(parts) >= 3:
                    front_matter = parts[1]
                    body = parts[2]
                    try:
                        meta = yaml.safe_load(front_matter) or {}
                    except Exception:
                        meta = {}
                    prompt = body.lstrip('\n')
                else:
                    prompt = content
            else:
                prompt = content

            # Build role entry
            role = {
                'name': name,
                'model': meta.get('model'),
                'has_pinned_model': bool(meta.get('model')),
                'temperature': meta.get('temperature'),
                'top_p': meta.get('top_p'),
                'use_tools': meta.get('use_tools'),
                'short_name': meta.get('short_name'),
                'prompt': prompt,
            }

            # Simple summary for list display
            summary_source = (prompt or '').strip()
            if summary_source:
                summary = summary_source.split('\n', 1)[0]
                if len(summary) > 80:
                    summary = summary[:77] + '...'
            else:
                summary = ''
            role['summary'] = summary

            roles.append(role)
        except Exception:
            # Ignore malformed role files
            continue

    # Sort roles alphabetically by name
    roles.sort(key=lambda r: r.get('name', ''))
    return roles


def _resolve_command_model(selected_agent, selected_role, selected_model):
    """Decide which model to pass explicitly via -m alongside --agent/-r.

    - Plain model (no role/agent): pass selected_model.
    - Role WITH a pinned model (front matter ``model:``): the pin wins; pass
      nothing and let the role's own model configuration apply.
    - Role WITHOUT a pin: pass selected_model so the app-selected model is
      used (previously aichat silently fell back to the config.yaml default).
    - Agent WITH a model override in its config: the override wins; pass
      nothing.
    - Agent WITHOUT an override: pass selected_model.
    """
    if selected_agent:
        try:
            config_dir = get_agent_config_dir()
            config_file = os.path.join(config_dir, selected_agent, 'config.yaml')
            if os.path.exists(config_file):
                with open(config_file, 'r') as f:
                    overrides = yaml.safe_load(f) or {}
                if overrides.get('model'):
                    return None
        except Exception as e:
            logging.warning(f"_resolve_command_model: failed to read agent config for '{selected_agent}': {e}")
        return selected_model

    if selected_role:
        try:
            for r in list_roles():
                if r.get('name') == selected_role:
                    if r.get('model'):
                        return None
                    break
        except Exception as e:
            logging.warning(f"_resolve_command_model: failed to inspect role '{selected_role}': {e}")
        return selected_model

    return selected_model


def get_roles():
    """Public API for QML to retrieve roles and the currently selected role."""
    try:
        # Ensure latest session config is loaded
        read_session_config_file()
        return {
            'roles': list_roles(),
            'selected_role': session_config.get('selected_role')
        }
    except Exception as e:
        logging.error(f"Error in get_roles(): {e}")
        return {
            'roles': [],
            'selected_role': None,
            'error': str(e)
        }


def set_selected_role(role_name):
    """Set the active role in session_config.

    When a role is selected, it takes precedence over the model when building
    aichat commands. Passing an empty string or None clears the active role.
    """
    global session_config
    try:
        logging.info(f"set_selected_role() called with: {role_name}")

        # Normalize empty/None to no role
        if not role_name:
            session_config['selected_role'] = None
        else:
            # Validate that the role exists
            roles = list_roles()
            valid_names = {r.get('name') for r in roles}
            if role_name not in valid_names:
                return {
                    'success': False,
                    'error': f"Role '{role_name}' not found",
                    'selected_role': session_config.get('selected_role')
                }
            session_config['selected_role'] = role_name
            # Mutual exclusion: clear agent when role is selected
            session_config['selected_agent'] = None

            # Optionally sync selected_model to the role's preferred model
            for r in roles:
                if r.get('name') == role_name:
                    model = r.get('model')
                    if model:
                        session_config['selected_model'] = model
                    break

        write_session_config_file()
        logging.info(f"set_selected_role() updated session_config: {session_config}")
        return {
            'success': True,
            'selected_role': session_config.get('selected_role'),
            'selected_model': session_config.get('selected_model')
        }
    except Exception as e:
        logging.error(f"Error in set_selected_role(): {e}")
        return {
            'success': False,
            'error': str(e),
            'selected_role': session_config.get('selected_role')
        }


def save_role(role_dict):
    """Create or update a role definition on disk.

    Expects a dict with at least `name` and `prompt`, and optional
    `model`, `temperature`, `top_p`, and `use_tools` fields.
    """
    try:
        name = (role_dict or {}).get('name')
        if not name:
            return {'success': False, 'error': 'Role name is required'}

        roles_dir = get_roles_dir()
        os.makedirs(roles_dir, exist_ok=True)

        filename = f"{name}.md"
        path = os.path.join(roles_dir, filename)

        meta = {}
        for key in ('model', 'temperature', 'top_p', 'use_tools', 'short_name'):
            if key in role_dict and role_dict[key] is not None and role_dict[key] != '':
                meta[key] = role_dict[key]

        front_matter = ''
        if meta:
            try:
                front_matter = yaml.safe_dump(meta, sort_keys=False).strip() + '\n'
            except Exception:
                # If we can't serialize meta, fall back to empty
                front_matter = ''

        prompt = (role_dict.get('prompt') or '').rstrip() + '\n'

        if front_matter:
            content = f"---\n{front_matter}---\n\n{prompt}"
        else:
            # No front matter, just write prompt
            content = prompt

        with open(path, 'w') as f:
            f.write(content)

        logging.info(f"Saved role '{name}' to {path}")
        return {'success': True, 'role': role_dict}
    except Exception as e:
        logging.error(f"Error in save_role(): {e}")
        return {'success': False, 'error': str(e)}


def import_sample_roles():
    """Import a set of pre-made sample roles.

    Creates role files for 'chef' and 'todo-digitizer' if they do not
    already exist.  Returns a dict with a list of imported role names.
    """
    samples = [
        {
            'name': 'chef',
            'prompt': ('You are a professional chef. When the user provides '
                       'ingredients, elaborate on them and provide detailed '
                       'instructions for the most common recipes that can be '
                       'made with those ingredients. Include preparation steps, '
                       'cooking times, and serving suggestions.'),
        },
        {
            'name': 'todo-digitizer',
            # Note: this role works best with a vision-capable model
            # (e.g. GPT-4o, Gemini Pro Vision).
            'prompt': ('You are a task-list converter. The user will send a '
                       'photo of a handwritten or printed to-do list. Convert '
                       'the contents into a clean Markdown checklist using '
                       '"- [ ]" syntax. Preserve the original wording as '
                       'closely as possible.'),
        },
    ]

    imported = []
    skipped = []
    try:
        roles_dir = get_roles_dir()
        os.makedirs(roles_dir, exist_ok=True)

        for sample in samples:
            path = os.path.join(roles_dir, f"{sample['name']}.md")
            if os.path.exists(path):
                skipped.append(sample['name'])
                continue

            result = save_role(sample)
            if result and result.get('success'):
                imported.append(sample['name'])
            else:
                skipped.append(sample['name'])

        logging.info(f"import_sample_roles: imported={imported}, skipped={skipped}")
        return {
            'success': True,
            'imported': imported,
            'skipped': skipped,
        }
    except Exception as e:
        logging.error(f"Error in import_sample_roles(): {e}")
        return {'success': False, 'error': str(e)}


def delete_role(role_name):
    """Delete a role definition from disk.

    If the deleted role is currently selected, clear selected_role.
    """
    global session_config
    try:
        if not role_name:
            return {'success': False, 'error': 'Role name is required'}

        roles_dir = get_roles_dir()
        path = os.path.join(roles_dir, f"{role_name}.md")

        if os.path.exists(path):
            os.remove(path)
            logging.info(f"Deleted role '{role_name}' from {path}")
        else:
            return {'success': False, 'error': f"Role file not found for '{role_name}'"}

        if session_config.get('selected_role') == role_name:
            session_config['selected_role'] = None
            write_session_config_file()

        return {'success': True}
    except Exception as e:
        logging.error(f"Error in delete_role(): {e}")
        return {'success': False, 'error': str(e)}


def test_role_connection(role_name):
    """Test connection using a specific aichat role.

    Runs `aichat --no-stream -r <role> "Hello"` and returns a
    success/error payload similar to test_connection.
    """
    try:
        if not check_aichat_installed():
            return {
                'success': False,
                'error': 'aichat command not found. Please ensure aichat binary for your arch is included in the click:\n'
                         '1. Install Rust: curl --proto \'=https\' --tlsv1.2 -sSf https://sh.rustup.rs | sh\n'
                         '2. Install aichat: cargo install aichat\n'
                         'Or download from: https://github.com/sigoden/aichat/releases'
            }

        aichat_path = get_aichat_path()
        cmd = [aichat_path, '--no-stream']
        if role_name:
            cmd.extend(['-r', role_name])
        cmd.append('Hello')

        env = os.environ.copy()
        env['AICHAT_FUNCTIONS_DIR'] = get_functions_dir()

        result = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            env=env,
            timeout=30
        )

        if result.returncode == 0:
            return {'success': True, 'message': 'Role connection successful'}
        else:
            error_msg = result.stderr.strip() if result.stderr else 'Unknown error'
            return {'success': False, 'error': error_msg}
    except subprocess.TimeoutExpired:
        return {'success': False, 'error': 'Connection timeout'}
    except FileNotFoundError:
        return {'success': False, 'error': 'aichat command not found'}
    except Exception as e:
        return {'success': False, 'error': str(e)}

# ========================================
# Functions Dir & Agent/Function Management
# ========================================

def get_functions_dir():
    """Get the aichat functions directory path and ensure it exists.

    Respects AICHAT_FUNCTIONS_DIR if set; otherwise uses
    ~/.local/share/aichat/functions.  We use the XDG_DATA_HOME location
    instead of ~/.config because the Ubuntu Touch AppArmor profile grants
    execute permission (ix) to ~/.local/share/<pkg>/** but NOT to
    ~/.config/<pkg>/**.
    """
    functions_dir = os.environ.get('AICHAT_FUNCTIONS_DIR')
    if not functions_dir:
        home_dir = os.path.expanduser('~')
        functions_dir = os.path.join(home_dir, '.local', 'share', 'aichat', 'functions')
    try:
        os.makedirs(functions_dir, exist_ok=True)
    except Exception:
        pass
    return functions_dir


def get_agents_base_dir():
    """Get the agents directory inside functions_dir."""
    agents_dir = os.path.join(get_functions_dir(), 'agents')
    try:
        os.makedirs(agents_dir, exist_ok=True)
    except Exception:
        pass
    return agents_dir


def get_agent_config_dir():
    """Get the per-agent config override directory (~/.config/aichat/agents/)."""
    home_dir = os.path.expanduser('~')
    config_dir = os.path.join(home_dir, '.config', 'aichat', 'agents')
    try:
        os.makedirs(config_dir, exist_ok=True)
    except Exception:
        pass
    return config_dir


def ensure_functions_dir(force=False):
    """Bootstrap the functions directory structure on first run.

    Creates the full directory tree, copies bundled runner scripts,
    deploys the check_connectivity tool, and sets AICHAT_FUNCTIONS_DIR.

    The heavy provisioning work (file copies, symlink repair, and the
    build-declarations.py subprocess) is guarded by a version marker so it
    only runs on first launch or after an app upgrade. Pass force=True to
    re-provision unconditionally. AICHAT_FUNCTIONS_DIR is always set.
    """
    try:
        functions_dir = get_functions_dir()

        # Always set the env var - callers rely on it every launch.
        os.environ['AICHAT_FUNCTIONS_DIR'] = functions_dir

        # Skip the expensive bootstrap when already provisioned for this version.
        marker_file = os.path.join(functions_dir, '.provisioned')
        if not force:
            try:
                if os.path.exists(marker_file):
                    with open(marker_file, 'r') as mf:
                        if mf.read().strip() == BOOTSTRAP_VERSION:
                            logging.info("Functions dir already provisioned; skipping bootstrap")
                            return
            except Exception as e:
                logging.warning(f"Could not read provisioning marker: {e}")

        logging.info("Provisioning functions directory (first run or version change)...")

        # Migrate from old location (~/.config/aichat/functions/) if it exists
        old_functions_dir = os.path.join(os.path.expanduser('~'), '.config', 'aichat', 'functions')
        if os.path.isdir(old_functions_dir) and old_functions_dir != functions_dir:
            for item in os.listdir(old_functions_dir):
                src = os.path.join(old_functions_dir, item)
                dst = os.path.join(functions_dir, item)
                if not os.path.exists(dst):
                    try:
                        if os.path.isdir(src):
                            shutil.copytree(src, dst)
                        else:
                            shutil.copy2(src, dst)
                        logging.info(f"Migrated {item} from old functions dir")
                    except Exception as e:
                        logging.warning(f"Failed to migrate {item}: {e}")

        # Create subdirectories
        for subdir in ['scripts', 'tools', 'agents', 'bin']:
            os.makedirs(os.path.join(functions_dir, subdir), exist_ok=True)

        # Find bundled scripts in the app package
        app_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        bundled_scripts_dir = os.path.join(app_dir, 'scripts')

        # Copy runner scripts if bundled versions exist
        for script_name in ['run-tool.py', 'run-agent.py', 'build-declarations.py']:
            src = os.path.join(bundled_scripts_dir, script_name)
            dst = os.path.join(functions_dir, 'scripts', script_name)
            if os.path.exists(src):
                shutil.copy2(src, dst)
                os.chmod(dst, 0o755)
                logging.info(f"Copied bundled script: {script_name}")

        # Deploy bundled tool scripts from the app package tools/ directory.
        # Each .py file is copied into the functions tools/ dir and gets a
        # corresponding bin/ symlink pointing at the run-tool.py runner.
        bundled_tools_dir = os.path.join(app_dir, 'tools')
        run_tool = os.path.join(functions_dir, 'scripts', 'run-tool.py')
        run_agent = os.path.join(functions_dir, 'scripts', 'run-agent.py')
        if os.path.isdir(bundled_tools_dir):
            for fname in os.listdir(bundled_tools_dir):
                if not fname.endswith('.py'):
                    continue
                src = os.path.join(bundled_tools_dir, fname)
                dst = os.path.join(functions_dir, 'tools', fname)
                shutil.copy2(src, dst)
                logging.info(f"Deployed bundled tool: {fname}")

                # Create/repair bin symlink
                tool_name = os.path.splitext(fname)[0]
                bin_link = os.path.join(functions_dir, 'bin', tool_name)
                try:
                    if os.path.lexists(bin_link):
                        os.remove(bin_link)
                    if os.path.exists(run_tool):
                        os.symlink(run_tool, bin_link)
                except Exception as e:
                    logging.warning(f"Could not create bin symlink for {tool_name}: {e}")

        # Repair any leftover bin/ symlinks that point to old locations
        bin_dir = os.path.join(functions_dir, 'bin')
        if os.path.isdir(bin_dir):
            for entry in os.listdir(bin_dir):
                link_path = os.path.join(bin_dir, entry)
                if os.path.islink(link_path):
                    target = os.readlink(link_path)
                    if target != run_tool and target != run_agent:
                        new_target = run_agent if 'run-agent' in target else run_tool
                        try:
                            os.remove(link_path)
                            os.symlink(new_target, link_path)
                            logging.info(f"Repaired bin symlink: {entry} -> {new_target}")
                        except Exception as e:
                            logging.warning(f"Failed to repair symlink {entry}: {e}")

        # Generate functions.json from all deployed tools
        generate_functions_json()

        # Create empty agents.txt if missing
        agents_txt = os.path.join(functions_dir, 'agents.txt')
        if not os.path.exists(agents_txt):
            with open(agents_txt, 'w') as f:
                f.write('')
            logging.info("Created empty agents.txt")

        # Mark this version as provisioned so subsequent launches skip the
        # expensive bootstrap (and the build-declarations.py subprocess).
        try:
            with open(marker_file, 'w') as mf:
                mf.write(BOOTSTRAP_VERSION)
            logging.info(f"Wrote provisioning marker: {BOOTSTRAP_VERSION}")
        except Exception as e:
            logging.warning(f"Could not write provisioning marker: {e}")

        logging.info(f"Functions dir provisioned; AICHAT_FUNCTIONS_DIR={functions_dir}")

    except Exception as e:
        logging.error(f"Error in ensure_functions_dir(): {e}")


# ---- Agent Management ----


def _get_agent_tools_env(agent_name):
    """Read the agent's config overrides and return its use_tools value.

    Returns the use_tools string (comma-separated tool names) or None
    if the agent has no tools configured.
    """
    if not agent_name:
        return None
    try:
        config_dir = get_agent_config_dir()
        config_file = os.path.join(config_dir, agent_name, 'config.yaml')
        if os.path.exists(config_file):
            with open(config_file, 'r') as f:
                config = yaml.safe_load(f) or {}
            use_tools = config.get('use_tools')
            if use_tools:
                return use_tools
    except Exception as e:
        logging.warning(f"_get_agent_tools_env: failed to read config for '{agent_name}': {e}")
    return None


def list_agents():
    """List available agents by scanning agents/ subdirectories for index.yaml."""
    agents = []
    agents_dir = get_agents_base_dir()

    if not os.path.isdir(agents_dir):
        return agents

    for entry in sorted(os.listdir(agents_dir)):
        agent_path = os.path.join(agents_dir, entry)
        index_file = os.path.join(agent_path, 'index.yaml')

        if not os.path.isdir(agent_path) or not os.path.exists(index_file):
            continue

        try:
            with open(index_file, 'r') as f:
                data = yaml.safe_load(f) or {}

            name = data.get('name', entry)
            description = data.get('description', '')
            instructions = data.get('instructions', '')
            has_tools = os.path.exists(os.path.join(agent_path, 'tools.py'))

            instructions_preview = ''
            if instructions:
                first_line = instructions.strip().split('\n', 1)[0]
                instructions_preview = first_line[:80] + '...' if len(first_line) > 80 else first_line

            agents.append({
                'name': name,
                'description': description,
                'version': data.get('version', ''),
                'instructions_preview': instructions_preview,
                'has_tools': has_tools,
                'conversation_starters': data.get('conversation_starters', [])
            })
        except Exception:
            continue

    return agents


def get_agents():
    """Public API for QML. Returns agents list and currently selected agent."""
    try:
        read_session_config_file()
        return {
            'agents': list_agents(),
            'selected_agent': session_config.get('selected_agent')
        }
    except Exception as e:
        logging.error(f"Error in get_agents(): {e}")
        return {
            'agents': [],
            'selected_agent': None,
            'error': str(e)
        }


def get_agent_detail(agent_name):
    """Return full agent data: index.yaml contents + config overrides + tools list."""
    try:
        if not agent_name:
            return None

        agents_dir = get_agents_base_dir()
        agent_path = os.path.join(agents_dir, agent_name)
        index_file = os.path.join(agent_path, 'index.yaml')

        if not os.path.exists(index_file):
            return None

        with open(index_file, 'r') as f:
            data = yaml.safe_load(f) or {}

        # Read config overrides if they exist
        config_overrides = {}
        config_dir = get_agent_config_dir()
        config_file = os.path.join(config_dir, agent_name, 'config.yaml')
        if os.path.exists(config_file):
            with open(config_file, 'r') as f:
                config_overrides = yaml.safe_load(f) or {}

        # List agent tools
        tools = []
        tools_py = os.path.join(agent_path, 'tools.py')
        if os.path.exists(tools_py):
            import ast
            try:
                with open(tools_py, 'r') as f:
                    tree = ast.parse(f.read())
                for node in ast.walk(tree):
                    if isinstance(node, ast.FunctionDef):
                        tools.append(node.name)
            except Exception:
                tools.append('(tools.py present but could not parse)')

        return {
            'name': data.get('name', agent_name),
            'description': data.get('description', ''),
            'version': data.get('version', ''),
            'instructions': data.get('instructions', ''),
            'variables': data.get('variables', []),
            'conversation_starters': data.get('conversation_starters', []),
            'documents': data.get('documents', []),
            'config_overrides': config_overrides,
            'tools': tools
        }
    except Exception as e:
        logging.error(f"Error in get_agent_detail(): {e}")
        return None


def save_agent(agent_dict):
    """Create or update an agent definition.

    Expects a dict with at least 'name', and optionally 'description',
    'instructions', 'version', 'conversation_starters', 'model', 'use_tools'.
    """
    try:
        name = (agent_dict or {}).get('name')
        if not name:
            return {'success': False, 'error': 'Agent name is required'}

        agents_dir = get_agents_base_dir()
        agent_path = os.path.join(agents_dir, name)
        os.makedirs(agent_path, exist_ok=True)

        # Build index.yaml data
        index_data = {
            'name': name,
            'description': agent_dict.get('description', ''),
            'version': agent_dict.get('version', '0.1.0'),
        }

        if agent_dict.get('instructions'):
            index_data['instructions'] = agent_dict['instructions']

        if agent_dict.get('conversation_starters'):
            starters = agent_dict['conversation_starters']
            if isinstance(starters, str):
                starters = [s.strip() for s in starters.split('\n') if s.strip()]
            index_data['conversation_starters'] = starters

        if agent_dict.get('variables'):
            index_data['variables'] = agent_dict['variables']

        if agent_dict.get('documents'):
            index_data['documents'] = agent_dict['documents']

        # Write index.yaml
        index_file = os.path.join(agent_path, 'index.yaml')
        with open(index_file, 'w') as f:
            yaml.dump(index_data, f, default_flow_style=False, sort_keys=False,
                      allow_unicode=True)

        # Handle config overrides (model, use_tools, temperature). Keys that
        # are explicitly present in the request replace the stored overrides
        # (even when set to None), so clearing a value in the UI takes effect
        # instead of leaving a stale override behind.
        provided_keys = [k for k in ('model', 'use_tools', 'temperature', 'short_name')
                         if k in agent_dict]
        if provided_keys:
            config_keys = {k: agent_dict[k] for k in provided_keys
                           if agent_dict[k] is not None and agent_dict[k] != ''}
            save_agent_config(name, config_keys)

        # Update agents.txt
        _update_agents_txt()

        # Create bin/ entry symlink if agent has tools
        if os.path.exists(os.path.join(agent_path, 'tools.py')):
            functions_dir = get_functions_dir()
            bin_link = os.path.join(functions_dir, 'bin', name)
            run_agent_script = os.path.join(functions_dir, 'scripts', 'run-agent.py')
            if not os.path.exists(bin_link) and os.path.exists(run_agent_script):
                try:
                    os.symlink(run_agent_script, bin_link)
                except Exception as e:
                    logging.warning(f"Could not create agent bin symlink: {e}")

        logging.info(f"Saved agent '{name}'")
        return {'success': True, 'agent': agent_dict}
    except Exception as e:
        logging.error(f"Error in save_agent(): {e}")
        return {'success': False, 'error': str(e)}


def delete_agent(agent_name):
    """Delete an agent definition and its config overrides."""
    global session_config
    try:
        if not agent_name:
            return {'success': False, 'error': 'Agent name is required'}

        agents_dir = get_agents_base_dir()
        agent_path = os.path.join(agents_dir, agent_name)

        if os.path.isdir(agent_path):
            shutil.rmtree(agent_path)
            logging.info(f"Deleted agent directory: {agent_path}")
        else:
            return {'success': False, 'error': f"Agent '{agent_name}' not found"}

        # Remove bin symlink if it exists
        functions_dir = get_functions_dir()
        bin_link = os.path.join(functions_dir, 'bin', agent_name)
        if os.path.islink(bin_link):
            os.remove(bin_link)

        # Remove config overrides
        config_dir = get_agent_config_dir()
        agent_config_path = os.path.join(config_dir, agent_name)
        if os.path.isdir(agent_config_path):
            shutil.rmtree(agent_config_path)

        # Update agents.txt
        _update_agents_txt()

        # Clear selection if this agent was active
        if session_config.get('selected_agent') == agent_name:
            session_config['selected_agent'] = None
            write_session_config_file()

        return {'success': True}
    except Exception as e:
        logging.error(f"Error in delete_agent(): {e}")
        return {'success': False, 'error': str(e)}


def set_selected_agent(agent_name):
    """Set the active agent in session_config.

    When an agent is selected it takes precedence over role and model.
    Selecting an agent clears selected_role (mutual exclusion).
    """
    global session_config
    try:
        logging.info(f"set_selected_agent() called with: {agent_name}")

        if not agent_name:
            session_config['selected_agent'] = None
        else:
            # Validate the agent exists
            agents = list_agents()
            valid_names = {a.get('name') for a in agents}
            if agent_name not in valid_names:
                return {
                    'success': False,
                    'error': f"Agent '{agent_name}' not found",
                    'selected_agent': session_config.get('selected_agent')
                }
            session_config['selected_agent'] = agent_name
            # Mutual exclusion: clear role when agent is selected
            session_config['selected_role'] = None

        write_session_config_file()
        logging.info(f"set_selected_agent() updated session_config: {session_config}")
        return {
            'success': True,
            'selected_agent': session_config.get('selected_agent'),
            'selected_role': session_config.get('selected_role')
        }
    except Exception as e:
        logging.error(f"Error in set_selected_agent(): {e}")
        return {
            'success': False,
            'error': str(e),
            'selected_agent': session_config.get('selected_agent')
        }


def save_agent_config(agent_name, config_dict):
    """Write per-agent config overrides to ~/.config/aichat/agents/<name>/config.yaml."""
    try:
        if not agent_name:
            return {'success': False, 'error': 'Agent name is required'}

        config_dir = get_agent_config_dir()
        agent_config_dir = os.path.join(config_dir, agent_name)
        os.makedirs(agent_config_dir, exist_ok=True)

        config_file = os.path.join(agent_config_dir, 'config.yaml')
        with open(config_file, 'w') as f:
            yaml.dump(config_dict, f, default_flow_style=False, sort_keys=False)

        logging.info(f"Saved agent config for '{agent_name}'")
        return {'success': True}
    except Exception as e:
        logging.error(f"Error in save_agent_config(): {e}")
        return {'success': False, 'error': str(e)}


def test_agent_connection(agent_name):
    """Test an agent by running aichat --no-stream --agent <name> 'Hello'."""
    try:
        if not check_aichat_installed():
            return {'success': False, 'error': 'aichat command not found'}

        aichat_path = get_aichat_path()
        cmd = [aichat_path, '--no-stream']
        if agent_name:
            cmd.extend(['--agent', agent_name])
        cmd.append('Hello')

        env = os.environ.copy()
        env['AICHAT_FUNCTIONS_DIR'] = get_functions_dir()

        result = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=30)

        if result.returncode == 0:
            return {'success': True, 'message': 'Agent connection successful'}
        else:
            error_msg = result.stderr.strip() if result.stderr else 'Unknown error'
            return {'success': False, 'error': error_msg}
    except subprocess.TimeoutExpired:
        return {'success': False, 'error': 'Connection timeout'}
    except Exception as e:
        return {'success': False, 'error': str(e)}


def _update_agents_txt():
    """Rebuild agents.txt from the agents/ directory contents."""
    try:
        functions_dir = get_functions_dir()
        agents_dir = os.path.join(functions_dir, 'agents')
        agents_txt = os.path.join(functions_dir, 'agents.txt')

        agent_names = []
        if os.path.isdir(agents_dir):
            for entry in sorted(os.listdir(agents_dir)):
                index_file = os.path.join(agents_dir, entry, 'index.yaml')
                if os.path.isdir(os.path.join(agents_dir, entry)) and os.path.exists(index_file):
                    agent_names.append(entry)

        with open(agents_txt, 'w') as f:
            f.write('\n'.join(agent_names) + '\n' if agent_names else '')

        logging.info(f"Updated agents.txt with {len(agent_names)} agents")
    except Exception as e:
        logging.error(f"Error updating agents.txt: {e}")


# ---- Function/Tool Management ----

def list_functions():
    """List available tools by reading functions.json and scanning tools/ directory."""
    functions = []
    functions_dir = get_functions_dir()

    # Read functions.json for declarations
    functions_json_path = os.path.join(functions_dir, 'functions.json')
    declarations = {}
    if os.path.exists(functions_json_path):
        try:
            with open(functions_json_path, 'r') as f:
                decl_list = json.load(f)
            if isinstance(decl_list, list):
                for d in decl_list:
                    declarations[d.get('name', '')] = d
        except Exception:
            pass

    # Scan tools/ directory for Python scripts
    tools_dir = os.path.join(functions_dir, 'tools')
    if os.path.isdir(tools_dir):
        for path in sorted(glob.glob(os.path.join(tools_dir, '*.py'))):
            name = os.path.splitext(os.path.basename(path))[0]
            decl = declarations.get(name, {})
            functions.append({
                'name': name,
                'description': decl.get('description', ''),
                'parameters': decl.get('parameters', {}),
                'has_bin': os.path.exists(os.path.join(functions_dir, 'bin', name))
            })

    return functions


def get_functions():
    """Public API for QML. Returns functions list and calling config."""
    try:
        fc_config = get_function_calling_config()
        return {
            'functions': list_functions(),
            'function_calling_enabled': fc_config.get('function_calling', True),
            'use_tools': fc_config.get('use_tools', '')
        }
    except Exception as e:
        logging.error(f"Error in get_functions(): {e}")
        return {
            'functions': [],
            'function_calling_enabled': True,
            'use_tools': '',
            'error': str(e)
        }


def save_function(func_dict):
    """Create a Python tool script, regenerate functions.json, and create bin/ symlink."""
    try:
        name = (func_dict or {}).get('name')
        if not name:
            return {'success': False, 'error': 'Function name is required'}

        functions_dir = get_functions_dir()
        tools_dir = os.path.join(functions_dir, 'tools')
        os.makedirs(tools_dir, exist_ok=True)

        # Write tool script if code is provided
        if func_dict.get('code'):
            tool_path = os.path.join(tools_dir, f'{name}.py')
            with open(tool_path, 'w') as f:
                f.write(func_dict['code'])

        # Create bin/ symlink
        bin_link = os.path.join(functions_dir, 'bin', name)
        run_tool = os.path.join(functions_dir, 'scripts', 'run-tool.py')
        if not os.path.exists(bin_link) and os.path.exists(run_tool):
            try:
                os.symlink(run_tool, bin_link)
            except Exception as e:
                logging.warning(f"Could not create function bin symlink: {e}")

        # Regenerate functions.json
        generate_functions_json()

        logging.info(f"Saved function '{name}'")
        return {'success': True}
    except Exception as e:
        logging.error(f"Error in save_function(): {e}")
        return {'success': False, 'error': str(e)}


def delete_function(func_name):
    """Remove a tool script, its bin/ symlink, and update functions.json."""
    try:
        if not func_name:
            return {'success': False, 'error': 'Function name is required'}

        functions_dir = get_functions_dir()

        # Remove tool script
        tool_path = os.path.join(functions_dir, 'tools', f'{func_name}.py')
        if os.path.exists(tool_path):
            os.remove(tool_path)
        else:
            return {'success': False, 'error': f"Function '{func_name}' not found"}

        # Remove bin symlink
        bin_link = os.path.join(functions_dir, 'bin', func_name)
        if os.path.islink(bin_link) or os.path.exists(bin_link):
            os.remove(bin_link)

        # Regenerate functions.json
        generate_functions_json()

        logging.info(f"Deleted function '{func_name}'")
        return {'success': True}
    except Exception as e:
        logging.error(f"Error in delete_function(): {e}")
        return {'success': False, 'error': str(e)}


def generate_functions_json():
    """Regenerate functions.json from tools/*.py using build-declarations.py or fallback."""
    try:
        functions_dir = get_functions_dir()
        build_script = os.path.join(functions_dir, 'scripts', 'build-declarations.py')
        tools_dir = os.path.join(functions_dir, 'tools')
        functions_json_path = os.path.join(functions_dir, 'functions.json')

        # Try using build-declarations.py first
        if os.path.exists(build_script):
            try:
                env = os.environ.copy()
                env['LLM_FUNCTIONS_DIR'] = functions_dir
                result = subprocess.run(
                    [sys.executable, build_script, '--tools-dir', tools_dir],
                    capture_output=True, text=True, env=env, timeout=15
                )
                if result.returncode == 0 and result.stdout.strip():
                    with open(functions_json_path, 'w') as f:
                        f.write(result.stdout)
                    logging.info("Regenerated functions.json via build-declarations.py")
                    return {'success': True}
            except Exception as e:
                logging.warning(f"build-declarations.py failed, using fallback: {e}")

        # Fallback: simple AST-based parser
        import ast
        declarations = []
        if os.path.isdir(tools_dir):
            for path in sorted(glob.glob(os.path.join(tools_dir, '*.py'))):
                name = os.path.splitext(os.path.basename(path))[0]
                try:
                    with open(path, 'r') as f:
                        tree = ast.parse(f.read())

                    for node in ast.walk(tree):
                        if isinstance(node, ast.FunctionDef) and node.name == 'run':
                            docstring = ast.get_docstring(node) or ''
                            params = {}
                            required = []
                            for arg in node.args.args:
                                if arg.arg != 'self':
                                    params[arg.arg] = {"type": "string", "description": ""}
                                    required.append(arg.arg)

                            declarations.append({
                                "name": name,
                                "description": docstring,
                                "parameters": {
                                    "type": "object",
                                    "properties": params,
                                    "required": required
                                }
                            })
                            break
                except Exception:
                    continue

        with open(functions_json_path, 'w') as f:
            json.dump(declarations, f, indent=2)

        logging.info(f"Generated functions.json with {len(declarations)} declarations (fallback)")
        return {'success': True}
    except Exception as e:
        logging.error(f"Error generating functions.json: {e}")
        return {'success': False, 'error': str(e)}


def get_function_calling_config():
    """Read function_calling and use_tools from config.yaml."""
    try:
        config = read_aichat_config()
        config_dict = yaml.safe_load(config.get('content', '')) or {}
        return {
            'function_calling': config_dict.get('function_calling', True),
            'use_tools': config_dict.get('use_tools', '')
        }
    except Exception:
        return {'function_calling': True, 'use_tools': ''}


def set_function_calling_config(enabled, use_tools=None):
    """Update function_calling and use_tools in config.yaml."""
    try:
        config = read_aichat_config()
        config_dict = yaml.safe_load(config.get('content', '')) or {}

        config_dict['function_calling'] = bool(enabled)
        if use_tools is not None:
            if use_tools:
                config_dict['use_tools'] = use_tools
            elif 'use_tools' in config_dict:
                del config_dict['use_tools']

        result = write_aichat_config(config_dict)
        return result
    except Exception as e:
        logging.error(f"Error in set_function_calling_config(): {e}")
        return {'success': False, 'error': str(e)}


def deploy_bundled_tools():
    """Deploy/redeploy all bundled tools from the app package tools/ directory."""
    try:
        functions_dir = get_functions_dir()
        app_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        bundled_tools_dir = os.path.join(app_dir, 'tools')
        run_tool = os.path.join(functions_dir, 'scripts', 'run-tool.py')

        os.makedirs(os.path.join(functions_dir, 'tools'), exist_ok=True)
        os.makedirs(os.path.join(functions_dir, 'bin'), exist_ok=True)

        if os.path.isdir(bundled_tools_dir):
            for fname in os.listdir(bundled_tools_dir):
                if not fname.endswith('.py'):
                    continue
                src = os.path.join(bundled_tools_dir, fname)
                dst = os.path.join(functions_dir, 'tools', fname)
                shutil.copy2(src, dst)

                tool_name = os.path.splitext(fname)[0]
                bin_link = os.path.join(functions_dir, 'bin', tool_name)
                if os.path.lexists(bin_link):
                    os.remove(bin_link)
                if os.path.exists(run_tool):
                    os.symlink(run_tool, bin_link)

        # Regenerate functions.json
        generate_functions_json()

        return {'success': True, 'message': 'Bundled tools deployed successfully'}
    except Exception as e:
        logging.error(f"Error deploying bundled tools: {e}")
        return {'success': False, 'error': str(e)}


def get_chat_history():
    """Get list of past chats from aichat sessions"""
    try:
        sessions_dir = get_aichat_sessions_dir()
        # Looking for chat sessions
        if not os.path.exists(sessions_dir):
            # Sessions directory not found
            return []
        
        sessions = []
        session_files = glob.glob(os.path.join(sessions_dir, '*.yaml'))
        # Found session files
        
        for session_file in session_files:
            try:
                with open(session_file, 'r') as f:
                    session_data = yaml.safe_load(f)
                
                if not session_data or 'messages' not in session_data:
                    continue
                
                # Extract session info
                session_name = os.path.splitext(os.path.basename(session_file))[0]
                messages = session_data.get('messages', [])
                
                # Generate title from first user message
                title = "Untitled Chat"
                
                if messages:
                    for msg in messages:
                        if msg.get('role') == 'user':
                            content = msg.get('content', '').strip()
                            if content:
                                # Extract key words for title (first few meaningful words)
                                words = content.split()
                                # Filter out common words and take first 4-6 meaningful words
                                meaningful_words = []
                                skip_words = {'the', 'a', 'an', 'is', 'are', 'was', 'were', 'be', 'been', 'being', 'have', 'has', 'had', 'do', 'does', 'did', 'will', 'would', 'could', 'should', 'can', 'may', 'might', 'must', 'shall', 'to', 'of', 'in', 'on', 'at', 'by', 'for', 'with', 'from', 'up', 'about', 'into', 'through', 'during', 'before', 'after', 'above', 'below', 'between', 'among', 'and', 'or', 'but', 'so', 'if', 'when', 'where', 'why', 'how', 'what', 'who', 'which', 'that', 'this', 'these', 'those'}
                                
                                for word in words[:10]:  # Look at first 10 words max
                                    clean_word = word.lower().strip('.,!?;:"()[]{}')
                                    if clean_word and clean_word not in skip_words and len(clean_word) > 2:
                                        meaningful_words.append(word)
                                        if len(meaningful_words) >= 5:  # Take up to 5 meaningful words
                                            break
                                
                                if meaningful_words:
                                    title = ' '.join(meaningful_words)
                                    # Limit title length
                                    if len(title) > 50:
                                        title = title[:47] + '...'
                                else:
                                    # Fallback to first 50 characters if no meaningful words found
                                    title = content[:50] + '...' if len(content) > 50 else content
                            break
                
                # Get file modification time as timestamp
                mtime = os.path.getmtime(session_file)
                timestamp = datetime.fromtimestamp(mtime).isoformat()
                
                # Keep messages as-is (raw markdown) for Qt to render natively
                session_entry = {
                    'id': session_name,
                    'title': title,
                    'messages': messages,
                    'timestamp': timestamp,
                    'model': session_data.get('model', 'unknown'),
                    'session_file': session_file
                }
                
                # Created session entry
                sessions.append(session_entry)
                
            except Exception as e:
                # Error reading session file
                continue
        
        # Sort by timestamp (newest first)
        sessions.sort(key=lambda x: x['timestamp'], reverse=True)
        # Returning chat sessions
        return sessions
        
    except Exception as e:
        # Error getting chat history
        return []

def delete_chat(chat_id):
    """Delete a chat session"""
    try:
        sessions_dir = get_aichat_sessions_dir()
        session_file = os.path.join(sessions_dir, f"{chat_id}.yaml")
        
        # Attempting to delete chat session
        
        if os.path.exists(session_file):
            os.remove(session_file)
            # Successfully deleted session
            return True
        else:
            # Session file not found
            return False
            
    except Exception as e:
        # Error deleting chat session
        return False

def delete_all_chats():
    """Delete all chat sessions"""
    try:
        sessions_dir = get_aichat_sessions_dir()
        
        if not os.path.exists(sessions_dir):
            return True
        
        # Get all session files
        session_files = glob.glob(os.path.join(sessions_dir, '*.yaml'))
        
        # Delete each session file
        for session_file in session_files:
            try:
                os.remove(session_file)
            except Exception as e:
                # Continue deleting other files even if one fails
                continue
        
        return True
        
    except Exception as e:
        return False

def get_available_models():
    """Get list of available models from config.yaml"""
    try:
        aichat_config = read_aichat_config()
        return aichat_config.get('models', [])
    except Exception as e:
        # Error getting available models
        return []

def continue_session(session_id, message, files=None):
    """Continue an existing aichat session with a new message.

    Priority: agent > role > model. When a role or agent is selected it is
    passed via -r/--agent; the app-selected model is still passed via -m
    unless the role pins a model (front matter) or the agent overrides one
    (see _resolve_command_model), so the user's model choice always applies.

    ``files`` is an optional list of file URL strings (file://...) received via
    Content Hub.
    """
    # Continue existing session
    
    try:
        # First check if aichat is installed
        if not check_aichat_installed():
            return "Error: aichat command not found. Please install aichat first."
        
        # Use aichat command line tool with existing session
        aichat_path = get_aichat_path()
        selected_role = session_config.get('selected_role')
        selected_model = session_config.get('selected_model')
        selected_agent = session_config.get('selected_agent')
        
        cmd = [aichat_path, '--no-stream', '--save-session', '-s', session_id]
        
        # Priority: agent > role > model
        if selected_agent:
            cmd.extend(['--agent', selected_agent])
        elif selected_role:
            cmd.extend(['-r', selected_role])
        
        # Pass the app-selected model explicitly unless the role pins a model
        # or the agent overrides one.
        effective_model = _resolve_command_model(selected_agent, selected_role, selected_model)
        if effective_model:
            cmd.extend(['-m', effective_model])
        
        # Attach files via -f flags
        local_files = _prepare_file_paths(files or [])
        for fpath in local_files:
            cmd.extend(['-f', fpath])
        
        cmd.append(message)
        
        # Set environment variables for aichat
        env = os.environ.copy()
        env['AICHAT_FUNCTIONS_DIR'] = get_functions_dir()
        
        # Enable tools only when an agent is selected with configured tools
        if selected_agent:
            agent_tools = _get_agent_tools_env(selected_agent)
            if agent_tools:
                env['AICHAT_USE_TOOLS'] = agent_tools
        
        # Run aichat command
        result = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            env=env,
            timeout=120
        )
        
        # Command completed
        
        if result.returncode == 0:
            response = result.stdout.strip()
            # Extract metadata: tool calls and model used
            tool_calls = _parse_tool_calls_from_session(session_id)
            model_used = session_config.get('selected_model', '')
            # Return dict with response and metadata for frontend
            return {
                'response': response,
                'tool_calls': tool_calls,
                'model_used': model_used
            }
        else:
            error_msg = result.stderr.strip() if result.stderr else "未知错误"
            return {'response': f"Error: {error_msg}", 'tool_calls': [], 'model_used': ''}
            
    except subprocess.TimeoutExpired:
        return "Error: Request timed out"
    except FileNotFoundError:
        return "Error: aichat command not found. Please install aichat first."
    except Exception as e:
        return f"Error: {str(e)}"

def get_app_config():
    """Get current app configuration"""
    return app_config.copy()

def get_session_config_file():
    """Get path to session configuration file (separate from Qt Settings)"""
    try:
        # Use the same directory as app data - has write permissions
        config_dir = os.path.expanduser('~/.local/share/aichat')
        os.makedirs(config_dir, exist_ok=True)
        session_config_file = os.path.join(config_dir, 'aichat-backend-session.conf')
        return session_config_file
    except (PermissionError, OSError) as e:
        # Fall back to temp directory for Ubuntu Touch AppArmor restrictions
        config_dir = tempfile.gettempdir()
        session_config_file = os.path.join(config_dir, 'aichat-backend-session.conf')
        return session_config_file

def write_session_config_file():
    """Write session configuration to persistent file"""
    try:
        session_config_file = get_session_config_file()
        logging.info(f"Writing session config to: {session_config_file}")
        logging.info(f"Session config to write: {session_config}")
        
        # Write simple key=value format compatible with Qt Settings
        with open(session_config_file, 'w') as f:
            f.write("[aichat-session]\n")
            for key, value in session_config.items():
                if value is not None:
                    f.write(f"{key}={str(value)}\n")
        
        logging.info(f"Session config written successfully")
        return session_config_file
    except Exception as e:
        logging.error(f"Error writing session config: {e}")
        return None

def set_current_model_context(model_name):
    """Set the current model context (used when loading historical chats)"""
    global session_config
    try:
        logging.info(f"Setting current model context to: {model_name}")
        session_config['selected_model'] = model_name
        
        # Extract client from model name (e.g., "claude:model" -> "claude")
        if ':' in model_name:
            client = model_name.split(':', 1)[0]
            session_config['selected_client'] = client
            logging.info(f"Extracted client: {client}")
        
        # Save to persistent storage
        write_session_config_file()
        logging.info(f"Model context updated and saved")
        return {'success': True, 'model': model_name}
    except Exception as e:
        logging.error(f"Error setting model context: {e}")
        return {'success': False, 'error': str(e)}

def read_session_config_file():
    """Read session configuration from persistent file"""
    global session_config
    try:
        session_config_file = get_session_config_file()

        if os.path.exists(session_config_file):
            with open(session_config_file, 'r') as f:
                in_section = False
                for line in f:
                    line = line.strip()
                    if line == '[aichat-session]':
                        in_section = True
                        continue
                    elif line.startswith('[') and line.endswith(']'):
                        in_section = False
                        continue
                    
                    if in_section and '=' in line and not line.startswith('#'):
                        key, value = line.split('=', 1)
                        # Convert string values back to appropriate types
                        if value.lower() == 'true':
                            session_config[key] = True
                        elif value.lower() == 'false':
                            session_config[key] = False
                        elif value == 'None' or value == '':
                            session_config[key] = None
                        else:
                            session_config[key] = value
            logging.debug("Loaded session config")
    except Exception as e:
        logging.error(f"Error reading session config: {e}")
        # Use defaults if loading fails
        pass

def write_app_config_file():
    """Write app configuration to separate file"""
    try:
        # Use same directory logic as aichat config
        config_dir = os.path.expanduser('~/.local/share/aichat')
        os.makedirs(config_dir, exist_ok=True)
        app_config_file = os.path.join(config_dir, 'appconfig.conf')
    except (PermissionError, OSError) as e:
        # Fall back to temp directory for Ubuntu Touch AppArmor restrictions
        config_dir = tempfile.gettempdir()
        app_config_file = os.path.join(config_dir, 'aichat_appconfig.conf')
    
    # Write simple key=value format
    with open(app_config_file, 'w') as f:
        for key, value in app_config.items():
            f.write(f"{key}={str(value).lower()}\n")
    
    return app_config_file

def read_app_config_file():
    """Read app configuration from file"""
    global app_config
    try:
        config_dir = os.path.expanduser('~/.local/share/aichat')
        app_config_file = os.path.join(config_dir, 'appconfig.conf')
        
        if not os.path.exists(app_config_file):
            # Try temp directory fallback
            config_dir = tempfile.gettempdir()
            app_config_file = os.path.join(config_dir, 'aichat_appconfig.conf')
        
        if os.path.exists(app_config_file):
            with open(app_config_file, 'r') as f:
                for line in f:
                    line = line.strip()
                    if '=' in line and not line.startswith('#'):
                        key, value = line.split('=', 1)
                        # Convert string values back to appropriate types
                        if value.lower() == 'true':
                            app_config[key] = True
                        elif value.lower() == 'false':
                            app_config[key] = False
                        else:
                            app_config[key] = value
            print(f"App config loaded from: {app_config_file}")
        else:
            print("No app config file found, using defaults")
    except Exception as e:
        print(f"Error reading app config: {e}")

def update_app_config(new_config):
    """Update app configuration and write to file"""
    global app_config
    app_config.update(new_config)
    write_app_config_file()
    return {'success': True, 'message': 'App config updated successfully'}

# Removed read_config_from_file() - no longer needed since we only use aichat's config.yaml

def get_session_data(session_id):
    """Get full session data including messages for a specific session"""
    try:
        sessions_dir = get_aichat_sessions_dir()
        session_file = os.path.join(sessions_dir, f"{session_id}.yaml")
        
        # Load session data from file
        
        if not os.path.exists(session_file):
            # Session file not found
            return None
        
        with open(session_file, 'r') as f:
            session_data = yaml.safe_load(f)
        
        if not session_data or 'messages' not in session_data:
            # Invalid session data
            return None
        
        # Generate title from first user message
        title = "Untitled Chat"
        messages = session_data.get('messages', [])
        
        if messages:
            for msg in messages:
                if msg.get('role') == 'user':
                    content = msg.get('content', '').strip()
                    if content:
                        words = content.split()
                        meaningful_words = []
                        skip_words = {'the', 'a', 'an', 'and', 'or', 'but', 'in', 'on', 'at', 'to', 'for', 'of', 'with', 'by', 'is', 'are', 'was', 'were', 'be', 'been', 'have', 'has', 'had', 'do', 'does', 'did', 'will', 'would', 'could', 'should', 'may', 'might', 'can', 'i', 'you', 'he', 'she', 'it', 'we', 'they', 'me', 'him', 'her', 'us', 'them', 'my', 'your', 'his', 'her', 'its', 'our', 'their', 'this', 'that', 'these', 'those', 'what', 'when', 'where', 'why', 'how', 'please', 'thanks', 'thank', 'hello', 'hi', 'hey', 'ok', 'okay', 'yes', 'no'}
                        
                        for word in words[:10]:
                            clean_word = word.lower().strip('.,!?;:"()[]{}')
                            if clean_word and clean_word not in skip_words and len(clean_word) > 2:
                                meaningful_words.append(word)
                                if len(meaningful_words) >= 5:
                                    break
                        
                        if meaningful_words:
                            title = ' '.join(meaningful_words)
                            if len(title) > 50:
                                title = title[:47] + '...'
                        else:
                            title = content[:50] + '...' if len(content) > 50 else content
                    break
        
        mtime = os.path.getmtime(session_file)
        timestamp = datetime.fromtimestamp(mtime).isoformat()
        
        # Keep messages as-is (raw markdown) for Qt to render natively
        session_result = {
            'id': session_id,
            'title': title,
            'messages': messages,
            'timestamp': timestamp,
            'model': session_data.get('model', 'unknown'),
            'session_file': session_file
        }
        
        # Session loaded successfully
        return session_result
        
    except Exception as e:
        # Error loading session
        return None

def markdown_to_html(text):
    """Convert Markdown text to HTML for display in QML Text component (legacy function - no longer used)"""
    # This function is kept for backward compatibility but is no longer used
    # since QML now supports native Markdown rendering with Text.MarkdownText
    return text

def test_python():
    """Test function to verify Python backend is working"""
    return "Python backend is working!"

def debug_session_config():
    """Debug function to check session config state"""
    global session_config
    session_config_file = get_session_config_file()
    file_exists = os.path.exists(session_config_file) if session_config_file else False
    
    log_dir = os.path.expanduser('~/.local/share/aichat')
    log_file_path = os.path.join(log_dir, 'aichat_debug.log')
    
    debug_info = {
        'session_config': session_config.copy(),
        'config_file_path': session_config_file,
        'config_file_exists': file_exists,
        'log_file_path': log_file_path
    }
    
    if file_exists:
        try:
            with open(session_config_file, 'r') as f:
                debug_info['file_content'] = f.read()
        except Exception as e:
            debug_info['file_read_error'] = str(e)
    
    # Also include recent log entries
    try:
        if os.path.exists(log_file_path):
            with open(log_file_path, 'r') as f:
                lines = f.readlines()
                debug_info['recent_log_entries'] = lines[-20:]  # Last 20 lines
        else:
            debug_info['log_file_missing'] = True
    except Exception as e:
        debug_info['log_read_error'] = str(e)
    
    return debug_info

def get_debug_log():
    """Get the contents of the debug log file"""
    try:
        log_dir = os.path.expanduser('~/.local/share/aichat')
        log_file = os.path.join(log_dir, 'aichat_debug.log')
        if os.path.exists(log_file):
            with open(log_file, 'r') as f:
                return f.read()
        else:
            return "Debug log file not found"
    except Exception as e:
        return f"Error reading debug log: {e}"


# ========================================
# Config Management Functions
# ========================================

def get_config_file_path():
    """Get the path to aichat's config.yaml file"""
    home_dir = os.path.expanduser('~')
    config_file = os.path.join(home_dir, '.config', 'aichat', 'config.yaml')
    return config_file


def backup_config():
    """Create a timestamped backup of config.yaml and manage backup rotation.
    
    Returns:
        dict: {success: bool, backup_path: str or None, message/error: str}
    """
    try:
        config_file = get_config_file_path()
        
        if not os.path.exists(config_file):
            return {'success': False, 'error': 'Config file does not exist'}
        
        # Create backup with timestamp
        timestamp = datetime.now().strftime('%Y%m%d-%H%M%S')
        backup_file = f"{config_file}.backup-{timestamp}"
        
        shutil.copy2(config_file, backup_file)
        logging.info(f"Created backup: {backup_file}")
        
        # Keep only last 5 backups
        config_dir = os.path.dirname(config_file)
        backup_pattern = os.path.join(config_dir, 'config.yaml.backup-*')
        backups = sorted(glob.glob(backup_pattern))
        
        # Remove old backups if more than 5
        if len(backups) > 5:
            for old_backup in backups[:-5]:
                try:
                    os.remove(old_backup)
                    logging.info(f"Removed old backup: {old_backup}")
                except Exception as e:
                    logging.warning(f"Could not remove old backup {old_backup}: {e}")
        
        return {
            'success': True,
            'backup_path': backup_file,
            'message': f'Backup created: {os.path.basename(backup_file)}'
        }
    except Exception as e:
        logging.error(f"Error creating backup: {e}")
        return {'success': False, 'error': str(e)}


def validate_config(config_dict):
    """Validate the structure of a config dictionary.
    
    Args:
        config_dict: Dictionary representing config.yaml structure
    
    Returns:
        dict: {valid: bool, errors: list of error strings}
    """
    errors = []
    
    if not isinstance(config_dict, dict):
        errors.append('Config must be a dictionary')
        return {'valid': False, 'errors': errors}
    
    # Check for clients array
    if 'clients' not in config_dict:
        errors.append('Config must contain "clients" key')
    elif not isinstance(config_dict['clients'], list):
        errors.append('"clients" must be a list')
    else:
        # Validate each client
        for i, client in enumerate(config_dict['clients']):
            if not isinstance(client, dict):
                errors.append(f'Client {i} must be a dictionary')
                continue
            
            # Check required client fields
            if 'type' not in client:
                errors.append(f'Client {i} missing required field: "type"')
            
            # Check models array if present
            if 'models' in client:
                if not isinstance(client['models'], list):
                    errors.append(f'Client {i} "models" must be a list')
                else:
                    # Validate each model
                    for j, model in enumerate(client['models']):
                        if not isinstance(model, dict):
                            errors.append(f'Client {i}, model {j} must be a dictionary')
                            continue
                        if 'name' not in model:
                            errors.append(f'Client {i}, model {j} missing required field: "name"')
    
    return {
        'valid': len(errors) == 0,
        'errors': errors
    }


def write_aichat_config(config_dict):
    """Write config dictionary to config.yaml with backup and validation.
    
    Args:
        config_dict: Dictionary representing the full config.yaml structure
    
    Returns:
        dict: {success: bool, message/error: str}
    """
    try:
        config_file = get_config_file_path()
        
        # Validate config structure first
        validation = validate_config(config_dict)
        if not validation['valid']:
            error_msg = 'Config validation failed: ' + '; '.join(validation['errors'])
            logging.error(error_msg)
            return {'success': False, 'error': error_msg}
        
        # Create backup before writing
        backup_result = backup_config()
        if not backup_result['success']:
            # Log warning but continue - backup failure shouldn't block writes
            logging.warning(f"Backup failed: {backup_result.get('error')}")
        
        # Write config to temp file first
        temp_file = config_file + '.tmp'
        with open(temp_file, 'w') as f:
            yaml.dump(config_dict, f, default_flow_style=False, sort_keys=False, allow_unicode=True)
        
        # Validate the written file by reading it back
        try:
            with open(temp_file, 'r') as f:
                test_read = yaml.safe_load(f)
            
            # Validate the reloaded config
            revalidation = validate_config(test_read)
            if not revalidation['valid']:
                os.remove(temp_file)
                error_msg = 'Written config validation failed: ' + '; '.join(revalidation['errors'])
                logging.error(error_msg)
                return {'success': False, 'error': error_msg}
        except Exception as e:
            os.remove(temp_file)
            return {'success': False, 'error': f'Failed to validate written config: {e}'}
        
        # Move temp file to actual config
        shutil.move(temp_file, config_file)
        
        # Invalidate cached config so it gets reloaded
        global cached_aichat_config
        cached_aichat_config = {}
        
        logging.info(f"Successfully wrote config to {config_file}")
        return {
            'success': True,
            'message': 'Configuration saved successfully'
        }
        
    except Exception as e:
        logging.error(f"Error writing config: {e}")
        # Try to restore from backup if write failed
        if backup_result.get('success') and backup_result.get('backup_path'):
            try:
                shutil.copy2(backup_result['backup_path'], config_file)
                logging.info(f"Restored config from backup after write failure")
            except Exception as restore_error:
                logging.error(f"Failed to restore from backup: {restore_error}")
        
        return {'success': False, 'error': str(e)}


def import_models_config():
    """Import config.yaml.example over the real config.yaml, backing up first.

    Returns:
        dict: {success: bool, message/error: str}
    """
    try:
        config_file = get_config_file_path()
        config_dir = os.path.dirname(config_file)

        # Locate the bundled example file
        app_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        bundled_example = os.path.join(app_dir, 'config.yaml.example')

        # Also check in the user's config dir
        user_example = os.path.join(config_dir, 'config.yaml.example')

        example_src = None
        if os.path.exists(bundled_example):
            example_src = bundled_example
        elif os.path.exists(user_example):
            example_src = user_example

        if not example_src:
            return {'success': False, 'error': 'config.yaml.example not found'}

        # Backup existing config if present
        if os.path.exists(config_file):
            backup_result = backup_config()
            if not backup_result['success']:
                logging.warning(f"Backup failed before import: {backup_result.get('error')}")

        # Copy example over the real config
        os.makedirs(config_dir, exist_ok=True)
        shutil.copy2(example_src, config_file)

        # Invalidate cached config
        global cached_aichat_config
        cached_aichat_config = {}

        logging.info(f"Imported models config from {example_src}")
        return {
            'success': True,
            'message': 'Models config imported from config.yaml.example'
        }
    except Exception as e:
        logging.error(f"Error importing models config: {e}")
        return {'success': False, 'error': str(e)}


def list_config_backups():
    """List available config backups.
    
    Returns:
        list: List of dicts with {path, timestamp, size} for each backup
    """
    try:
        config_file = get_config_file_path()
        config_dir = os.path.dirname(config_file)
        backup_pattern = os.path.join(config_dir, 'config.yaml.backup-*')
        backups = sorted(glob.glob(backup_pattern), reverse=True)  # Most recent first
        
        result = []
        for backup_path in backups:
            try:
                stat = os.stat(backup_path)
                timestamp = datetime.fromtimestamp(stat.st_mtime).isoformat()
                result.append({
                    'path': backup_path,
                    'filename': os.path.basename(backup_path),
                    'timestamp': timestamp,
                    'size': stat.st_size
                })
            except Exception as e:
                logging.warning(f"Could not stat backup {backup_path}: {e}")
        
        return result
    except Exception as e:
        logging.error(f"Error listing backups: {e}")
        return []


def restore_config_from_backup(backup_filename):
    """Restore config.yaml from a backup file.
    
    Args:
        backup_filename: Name of the backup file (e.g., 'config.yaml.backup-20260228-020145')
    
    Returns:
        dict: {success: bool, message/error: str}
    """
    try:
        config_file = get_config_file_path()
        config_dir = os.path.dirname(config_file)
        backup_path = os.path.join(config_dir, backup_filename)
        
        if not os.path.exists(backup_path):
            return {'success': False, 'error': 'Backup file not found'}
        
        # Validate backup file before restoring
        try:
            with open(backup_path, 'r') as f:
                backup_config = yaml.safe_load(f)
            
            validation = validate_config(backup_config)
            if not validation['valid']:
                return {
                    'success': False,
                    'error': 'Backup file validation failed: ' + '; '.join(validation['errors'])
                }
        except Exception as e:
            return {'success': False, 'error': f'Failed to read/validate backup: {e}'}
        
        # Create backup of current config before restoring
        backup_result = backup_config()
        if not backup_result['success']:
            logging.warning(f"Could not backup current config: {backup_result.get('error')}")
        
        # Restore from backup
        shutil.copy2(backup_path, config_file)
        
        # Invalidate cached config
        global cached_aichat_config
        cached_aichat_config = {}
        
        logging.info(f"Restored config from {backup_filename}")
        return {
            'success': True,
            'message': f'Configuration restored from {backup_filename}'
        }
    except Exception as e:
        logging.error(f"Error restoring from backup: {e}")
        return {'success': False, 'error': str(e)}


# ========================================
# Client Management Functions
# ========================================

def get_client_config(client_name):
    """Get the configuration for a specific client.
    
    Args:
        client_name: Name of the client to retrieve
    
    Returns:
        dict: Client configuration or None if not found
    """
    try:
        config = read_aichat_config()
        config_dict = yaml.safe_load(config.get('content', ''))
        
        if not config_dict or 'clients' not in config_dict:
            return None
        
        for client in config_dict['clients']:
            # Match by name (preferred) or type
            if client.get('name') == client_name or client.get('type') == client_name:
                return client
        
        return None
    except Exception as e:
        logging.error(f"Error getting client config: {e}")
        return None


def fetch_remote_models(client_name):
    """Fetch the list of available models from a provider's API.

    Args:
        client_name: Name (or type) of the client whose credentials/endpoint to use

    Returns:
        dict: {success: bool, models: [str], error: str}
    """
    import urllib.request
    import urllib.error
    import urllib.parse

    MAX_BYTES = 2 * 1024 * 1024  # model lists are tiny; cap to avoid memory exhaustion
    TIMEOUT = 15

    try:
        client = get_client_config(client_name)
        if not client:
            return {'success': False, 'error': f'Client "{client_name}" not found'}

        client_type = client.get('type', '')
        api_key = client.get('api_key') or ''
        api_base = (client.get('api_base') or '').rstrip('/')

        if client_type == 'openai':
            url = 'https://api.openai.com/v1/models'
        elif client_type == 'claude':
            url = 'https://api.anthropic.com/v1/models'
        elif client_type == 'openai-compatible':
            if not api_base:
                return {'success': False, 'error': 'This connection has no API base URL'}
            url = api_base + '/models'
        else:
            return {'success': False, 'error': f'Fetching model lists is not supported for provider type "{client_type}"'}

        # Guard against leaking the API key: only send credentials over HTTPS,
        # or to local/private endpoints (e.g. Ollama).
        parsed = urllib.parse.urlparse(url)
        host = parsed.hostname or ''
        is_local = (host in ('localhost', '::1') or host.startswith('127.')
                    or host.startswith('10.') or host.startswith('192.168.')
                    or re.match(r'^172\.(1[6-9]|2[0-9]|3[01])\.', host or '') is not None)
        if parsed.scheme != 'https' and not is_local:
            return {'success': False, 'error': 'Refusing to send the API key over a non-HTTPS URL. Please use an https:// API base URL.'}

        headers = {'User-Agent': 'aichat-ut/1.0'}
        # Only send credentials over HTTPS; local keyless endpoints (e.g.
        # Ollama) still work, but we never transmit a key in cleartext.
        if parsed.scheme == 'https':
            if client_type == 'claude':
                if api_key:
                    headers['x-api-key'] = api_key
                headers['anthropic-version'] = '2023-06-01'
            elif api_key:
                headers['Authorization'] = f'Bearer {api_key}'
        elif client_type == 'claude':
            headers['anthropic-version'] = '2023-06-01'

        # Drop credentials if a redirect crosses to a different host or
        # downgrades to plaintext HTTP
        class _SafeRedirectHandler(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, hdrs, newurl):
                new_parsed = urllib.parse.urlparse(newurl)
                if (new_parsed.hostname or '') != host or new_parsed.scheme != 'https':
                    req.headers.pop('Authorization', None)
                    req.headers.pop('x-api-key', None)
                return super().redirect_request(req, fp, code, msg, hdrs, newurl)

        opener = urllib.request.build_opener(_SafeRedirectHandler())
        req = urllib.request.Request(url, headers=headers)
        with opener.open(req, timeout=TIMEOUT) as resp:
            body = resp.read(MAX_BYTES + 1)

        if len(body) > MAX_BYTES:
            return {'success': False, 'error': 'The model list response was too large'}

        data = json.loads(body.decode('utf-8', errors='replace'))
        entries = data.get('data', [])
        models = sorted(str(m.get('id')) for m in entries if isinstance(m, dict) and m.get('id'))
        if not models:
            return {'success': False, 'error': 'The provider returned no models'}
        return {'success': True, 'models': models}
    except urllib.error.HTTPError as e:
        logging.error(f"fetch_remote_models HTTP error for {client_name}: {e.code}")
        if e.code in (401, 403):
            return {'success': False, 'error': 'The provider rejected the API key (authentication failed).'}
        return {'success': False, 'error': f'The provider returned an error (HTTP {e.code}).'}
    except urllib.error.URLError as e:
        logging.error(f"fetch_remote_models network error for {client_name}: {e.reason}")
        return {'success': False, 'error': f'Network error: {e.reason}'}
    except Exception as e:
        # Log only the exception type: exception messages may embed the URL,
        # which could contain credentials from a userinfo-style api_base.
        logging.error(f"fetch_remote_models failed for {client_name}: {type(e).__name__}")
        return {'success': False, 'error': 'Failed to fetch the model list from the provider.'}


def save_client_config(client_config):
    """Create or update a client configuration.
    
    Args:
        client_config: Dict with 'type', 'name' (optional), 'api_base' (optional), 'api_key' (optional)
    
    Returns:
        dict: {success: bool, message/error: str}
    """
    try:
        if not client_config or 'type' not in client_config:
            return {'success': False, 'error': 'Client type is required'}
        
        client_type = client_config['type']
        native_providers = ['openai', 'claude', 'gemini']
        
        # Type-specific validation
        if client_type == 'openai-compatible':
            if not client_config.get('name'):
                return {'success': False, 'error': 'Client name is required for openai-compatible providers'}
            if not client_config.get('api_base'):
                return {'success': False, 'error': 'API base URL is required for openai-compatible providers'}
        elif client_type == 'azure-openai':
            if not client_config.get('api_key'):
                return {'success': False, 'error': 'API key is required for azure-openai'}
            # azure-openai may have api_base, strip name
            if client_config.get('name'):
                client_config['name'] = None
        elif client_type in native_providers:
            # Native providers: strip name and api_base (type is the identity)
            if client_config.get('name'):
                logging.info(f"Stripping name '{client_config['name']}' from native provider '{client_type}'")
                client_config['name'] = None
            if client_config.get('api_base'):
                logging.info(f"Stripping api_base from native provider '{client_type}'")
                client_config['api_base'] = None
        
        # Read current config
        config = read_aichat_config()
        config_dict = yaml.safe_load(config.get('content', '')) or {}
        
        if 'clients' not in config_dict:
            config_dict['clients'] = []
        
        # Determine client identifier (name or type)
        client_identifier = client_config.get('name') or client_config.get('type')
        
        # Find existing client or create new one
        client_index = None
        for i, client in enumerate(config_dict['clients']):
            if client.get('name') == client_identifier or client.get('type') == client_identifier:
                client_index = i
                break
        
        # Build new client dict
        new_client = {'type': client_config['type']}
        
        if client_config.get('name'):
            new_client['name'] = client_config['name']
        if client_config.get('api_base'):
            new_client['api_base'] = client_config['api_base']
        if client_config.get('api_key'):
            new_client['api_key'] = client_config['api_key']
        
        # Preserve models array if updating existing client
        if client_index is not None:
            existing_models = config_dict['clients'][client_index].get('models', [])
            new_client['models'] = existing_models
            config_dict['clients'][client_index] = new_client
            action = 'updated'
        else:
            # New client
            new_client['models'] = []
            config_dict['clients'].append(new_client)
            action = 'created'
        
        # Write config
        result = write_aichat_config(config_dict)
        if result['success']:
            result['message'] = f'Client {client_identifier} {action} successfully'
        
        return result
    except Exception as e:
        logging.error(f"Error saving client config: {e}")
        return {'success': False, 'error': str(e)}


def delete_client_config(client_name):
    """Delete a client configuration.
    
    Args:
        client_name: Name or type of the client to delete
    
    Returns:
        dict: {success: bool, message/error: str, model_count: int}
    """
    try:
        if not client_name:
            return {'success': False, 'error': 'Client name is required'}
        
        # Read current config
        config = read_aichat_config()
        config_dict = yaml.safe_load(config.get('content', '')) or {}
        
        if 'clients' not in config_dict:
            return {'success': False, 'error': 'No clients found in config'}
        
        # Find and remove client
        model_count = 0
        new_clients = []
        found = False
        
        for client in config_dict['clients']:
            if client.get('name') == client_name or client.get('type') == client_name:
                found = True
                model_count = len(client.get('models', []))
                # Don't add to new_clients (effectively deleting it)
            else:
                new_clients.append(client)
        
        if not found:
            return {'success': False, 'error': f'Client "{client_name}" not found'}
        
        config_dict['clients'] = new_clients
        
        # Write config
        result = write_aichat_config(config_dict)
        if result['success']:
            result['message'] = f'Client "{client_name}" deleted successfully'
            result['model_count'] = model_count
        
        return result
    except Exception as e:
        logging.error(f"Error deleting client config: {e}")
        return {'success': False, 'error': str(e)}


# ========================================
# Model Management Functions
# ========================================

def get_model_config(client_name, model_name):
    """Get the configuration for a specific model.
    
    Args:
        client_name: Name of the client containing the model
        model_name: Name of the model to retrieve
    
    Returns:
        dict: Model configuration or None if not found
    """
    try:
        client = get_client_config(client_name)
        if not client or 'models' not in client:
            return None
        
        for model in client['models']:
            if model.get('name') == model_name:
                return model
        
        return None
    except Exception as e:
        logging.error(f"Error getting model config: {e}")
        return None


def save_model_config(client_name, model_config):
    """Create or update a model configuration within a client.
    
    Args:
        client_name: Name of the client to add/update model in
        model_config: Dict with 'name' (required) and optional fields:
                     max_input_tokens, max_output_tokens, temperature,
                      supports_vision, supports_function_calling,
                      require_max_tokens, input_price, output_price,
                      supports_temperature
    
    Returns:
        dict: {success: bool, message/error: str}
    """
    try:
        if not model_config or 'name' not in model_config:
            return {'success': False, 'error': 'Model name is required'}
        
        if not client_name:
            return {'success': False, 'error': 'Client name is required'}
        
        # Read current config
        config = read_aichat_config()
        config_dict = yaml.safe_load(config.get('content', '')) or {}
        
        if 'clients' not in config_dict:
            return {'success': False, 'error': 'No clients found in config'}
        
        # Find the client
        client_index = None
        for i, client in enumerate(config_dict['clients']):
            if client.get('name') == client_name or client.get('type') == client_name:
                client_index = i
                break
        
        if client_index is None:
            return {'success': False, 'error': f'Client "{client_name}" not found'}
        
        client = config_dict['clients'][client_index]
        
        # Ensure models array exists
        if 'models' not in client:
            client['models'] = []
        
        # Find existing model or create new one
        model_index = None
        for i, model in enumerate(client['models']):
            if model.get('name') == model_config['name']:
                model_index = i
                break
        
        # Build new model dict with only non-None values
        new_model = {'name': model_config['name']}
        
        # Optional numeric fields
        for field in ['max_input_tokens', 'max_output_tokens', 'input_price', 'output_price', 'temperature']:
            if field in model_config and model_config[field] is not None:
                # Convert to appropriate type
                try:
                    if field in ['input_price', 'output_price', 'temperature']:
                        new_model[field] = float(model_config[field])
                    else:
                        new_model[field] = int(model_config[field])
                except (ValueError, TypeError):
                    pass  # Skip invalid values
        
        # Optional boolean fields
        for field in ['supports_vision', 'supports_function_calling', 'supports_web_search', 'require_max_tokens', 'supports_temperature']:
            if field in model_config and model_config[field] is not None:
                new_model[field] = bool(model_config[field])
        
        # Models that reject the temperature parameter must never have it in
        # config.yaml, since aichat forwards it to the provider verbatim.
        if new_model.get('supports_temperature') is False:
            new_model.pop('temperature', None)
        
        # Optional string fields
        for field in ['type', 'short_name']:
            if field in model_config and model_config[field] is not None and str(model_config[field]) != '':
                new_model[field] = str(model_config[field])
        
        # Update or add model
        if model_index is not None:
            client['models'][model_index] = new_model
            action = 'updated'
        else:
            client['models'].append(new_model)
            action = 'created'
        
        # Write config
        result = write_aichat_config(config_dict)
        if result['success']:
            result['message'] = f'Model "{model_config["name"]}" {action} successfully in client "{client_name}"'
        
        return result
    except Exception as e:
        logging.error(f"Error saving model config: {e}")
        return {'success': False, 'error': str(e)}


def delete_model_config(client_name, model_name):
    """Delete a model configuration from a client.
    
    Args:
        client_name: Name of the client containing the model
        model_name: Name of the model to delete
    
    Returns:
        dict: {success: bool, message/error: str}
    """
    try:
        if not client_name or not model_name:
            return {'success': False, 'error': 'Client name and model name are required'}
        
        # Read current config
        config = read_aichat_config()
        config_dict = yaml.safe_load(config.get('content', '')) or {}
        
        if 'clients' not in config_dict:
            return {'success': False, 'error': 'No clients found in config'}
        
        # Find the client
        client_index = None
        for i, client in enumerate(config_dict['clients']):
            if client.get('name') == client_name or client.get('type') == client_name:
                client_index = i
                break
        
        if client_index is None:
            return {'success': False, 'error': f'Client "{client_name}" not found'}
        
        client = config_dict['clients'][client_index]
        
        if 'models' not in client:
            return {'success': False, 'error': f'No models found in client "{client_name}"'}
        
        # Find and remove model
        new_models = []
        found = False
        
        for model in client['models']:
            if model.get('name') == model_name:
                found = True
                # Don't add to new_models (effectively deleting it)
            else:
                new_models.append(model)
        
        if not found:
            return {'success': False, 'error': f'Model "{model_name}" not found in client "{client_name}"'}
        
        client['models'] = new_models
        
        # Write config
        result = write_aichat_config(config_dict)
        if result['success']:
            result['message'] = f'Model "{model_name}" deleted successfully from client "{client_name}"'
        
        return result
    except Exception as e:
        logging.error(f"Error deleting model config: {e}")
        return {'success': False, 'error': str(e)}

# ---- AppArmor Patching ----

_APPARMOR_PATCH_RULES = """
  # aichat-tool-patch: allow tool script execution
  /usr/bin/python3{,.[0-9],.[0-9][0-9]} ixr,
  /usr/bin/env ixr,
  /bin/ping ixr,
  /usr/bin/ping ixr,
  /usr/bin/nmcli ixr,
  /sbin/ip ixr,
  /bin/ip ixr,
  # end-aichat-tool-patch
"""


def check_apparmor_status():
    """Check whether the AppArmor patch is active.

    Tries to execute ``python3 --version`` via subprocess.  If it succeeds the
    profile has been patched (or is unconfined).  Returns a dict with
    ``patched`` bool and a human-readable ``message``.
    """
    try:
        result = subprocess.run(
            ['python3', '--version'],
            capture_output=True, text=True, timeout=5
        )
        if result.returncode == 0:
            return {
                'patched': True,
                'message': f'Tools enabled — {result.stdout.strip()} is accessible'
            }
        else:
            return {
                'patched': False,
                'message': 'python3 returned an error: ' + (result.stderr.strip() or 'unknown')
            }
    except PermissionError:
        return {'patched': False, 'message': 'Blocked by AppArmor — python3 execution denied'}
    except FileNotFoundError:
        return {'patched': False, 'message': 'python3 not found on this system'}
    except Exception as e:
        return {'patched': False, 'message': f'Check failed: {e}'}


def patch_apparmor(password):
    """Attempt to patch the running AppArmor profile to allow tool execution.

    Writes a small patch script to the app data directory, then runs it with
    ``sudo -S`` using the supplied *password*.  Returns a success/error dict.
    """
    try:
        if not password:
            return {'success': False, 'error': 'Password is required'}

        data_dir = os.path.expanduser('~/.local/share/aichat')
        os.makedirs(data_dir, exist_ok=True)
        script_path = os.path.join(data_dir, '_patch_apparmor.sh')

        script_content = '''#!/bin/bash
set -euo pipefail
PROFILE_FILE=$(ls /var/lib/apparmor/profiles/click_aichat_aichat_* 2>/dev/null | sort -V | tail -1)
if [ -z "$PROFILE_FILE" ]; then
    echo "ERROR: Could not find aichat AppArmor profile" >&2
    exit 1
fi
# Remove previous patch if present
TMPFILE=$(mktemp)
sed '/# aichat-tool-patch/,/# end-aichat-tool-patch/d' "$PROFILE_FILE" > "$TMPFILE"
# Inject rules before closing brace
PATCH_RULES='\n  # aichat-tool-patch: allow tool script execution\n  /usr/bin/python3{,.[0-9],.[0-9][0-9]} ixr,\n  /usr/bin/env ixr,\n  /bin/ping ixr,\n  /usr/bin/ping ixr,\n  /usr/bin/nmcli ixr,\n  /sbin/ip ixr,\n  /bin/ip ixr,\n  /usr/bin/sudo ixr,\n  # end-aichat-tool-patch\n'
sed -i "s|^}$|${PATCH_RULES}}|" "$TMPFILE"
cp "$TMPFILE" "$PROFILE_FILE"
rm -f "$TMPFILE"
/usr/sbin/apparmor_parser -r "$PROFILE_FILE"
echo "OK"
'''
        with open(script_path, 'w') as f:
            f.write(script_content)
        os.chmod(script_path, 0o755)

        result = subprocess.run(
            ['sudo', '-S', 'bash', script_path],
            input=password + '\n',
            capture_output=True, text=True, timeout=15
        )

        # Clean up
        try:
            os.remove(script_path)
        except Exception:
            pass

        if result.returncode == 0 and 'OK' in result.stdout:
            logging.info("AppArmor profile patched successfully")
            return {'success': True, 'message': 'AppArmor profile patched. Tool execution is now enabled.'}
        else:
            error = result.stderr.strip() or result.stdout.strip() or 'Unknown error'
            logging.error(f"AppArmor patch failed: {error}")
            return {'success': False, 'error': error}
    except subprocess.TimeoutExpired:
        return {'success': False, 'error': 'Command timed out'}
    except Exception as e:
        logging.error(f"Error in patch_apparmor(): {e}")
        return {'success': False, 'error': str(e)}


# Initialize configurations on module load
try:
    logging.info("Initializing backend configurations...")
    read_app_config_file()  # Load app config from file if it exists
    read_session_config_file()  # Load session config from file if it exists
    ensure_functions_dir()  # Bootstrap functions directory structure
    logging.info(f"Initial session_config after module load: {session_config}")
    # No longer loading backend config from separate file - using aichat's config.yaml only
except Exception as e:
    logging.error(f"Error during backend initialization: {e}")
    pass  # Use defaults if loading fails

# Remove initialization code that causes module import to fail
# Config file will be created when needed by functions

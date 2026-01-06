# fish-nanogpt - Use LLM to interpret natural language commands

# Configuration
set -q XDG_CONFIG_HOME; or set XDG_CONFIG_HOME ~/.config
set -g FISH_NANOGPT_CONFIG_DIR "$XDG_CONFIG_HOME/fish-nanogpt"
set -g FISH_NANOGPT_CONFIG_FILE "$FISH_NANOGPT_CONFIG_DIR/config"

# Default values
set -g FISH_NANOGPT_API_KEY ""
set -g FISH_NANOGPT_MODEL "zai-org/glm-4.7"
set -g FISH_NANOGPT_CONFIRM "true"
set -g FISH_NANOGPT_API_URL "https://nano-gpt.com/api/v1/chat/completions"
set -g FISH_NANOGPT_TIMEOUT 30

# Dangerous command patterns (glob-style)
set -g FISH_NANOGPT_DANGEROUS_PATTERNS \
    '*rm -rf /*' \
    '*rm -rf ~*' \
    '*rm -rf .*' \
    '*mkfs.*' \
    '*dd if=*' \
    '*> /dev/sd*' \
    '*chmod -R 777 /*' \
    '*chmod 777 /*' \
    '*:(){ :|:& };:*'

# Load configuration from file
function _nanogpt_load_config
    if test -f "$FISH_NANOGPT_CONFIG_FILE"
        while read -l line
            # Skip comments and empty lines
            string match -q "#*" "$line"; and continue
            test -z "$line"; and continue
            
            # Split key=value
            set -l kv (string split -m 1 = "$line")
            if test (count $kv) -eq 2
                set -l key (string trim $kv[1])
                set -l value (string trim $kv[2])
                
                switch $key
                    case api_key
                        set -g FISH_NANOGPT_API_KEY "$value"
                    case model
                        set -g FISH_NANOGPT_MODEL "$value"
                    case confirm
                        set -g FISH_NANOGPT_CONFIRM "$value"
                    case timeout
                        set -g FISH_NANOGPT_TIMEOUT "$value"
                end
            end
        end < "$FISH_NANOGPT_CONFIG_FILE"
    end
end

# Create default config file if it doesn't exist
function _nanogpt_init_config
    if not test -f "$FISH_NANOGPT_CONFIG_FILE"
        mkdir -p "$FISH_NANOGPT_CONFIG_DIR"
        
        echo "# fish-nanogpt configuration" > "$FISH_NANOGPT_CONFIG_FILE"
        echo "# Get your API key from https://nano-gpt.com/api" >> "$FISH_NANOGPT_CONFIG_FILE"
        echo "" >> "$FISH_NANOGPT_CONFIG_FILE"
        echo "api_key=" >> "$FISH_NANOGPT_CONFIG_FILE"
        echo "model=zai-org/glm-4.7" >> "$FISH_NANOGPT_CONFIG_FILE"
        echo "confirm=true" >> "$FISH_NANOGPT_CONFIG_FILE"
        echo "timeout=30" >> "$FISH_NANOGPT_CONFIG_FILE"
        
        echo "fish-nanogpt: Created config file at $FISH_NANOGPT_CONFIG_FILE"
        echo "fish-nanogpt: Please add your API key from https://nano-gpt.com/api"
    end
end

# Check if command is dangerous
function _nanogpt_check_dangerous
    set -l cmd $argv[1]
    for pattern in $FISH_NANOGPT_DANGEROUS_PATTERNS
        if string match -q -g "$pattern" -- "$cmd"
            return 0 # Is dangerous
        end
    end
    
    # Check for sudo with dangerous commands
    if string match -q "*sudo*rm*-rf*" -- "$cmd"
        or string match -q "*sudo*mkfs*" -- "$cmd"
        or string match -q "*sudo*dd*" -- "$cmd"
        return 0
    end
    
    return 1 # Not dangerous
end

# Get git context if in a git repo
function _nanogpt_git_context
    if type -q git; and git rev-parse --is-inside-work-tree >/dev/null 2>&1
        set -l branch (git branch --show-current 2>/dev/null)
        set -l git_changes (git status --porcelain 2>/dev/null | wc -l | string trim)
        echo "Git branch: $branch ($git_changes uncommitted changes)"
    end
end

# Get OS/platform info
function _nanogpt_os_context
    set -l os_name (uname -s)
    set -l os_info "$os_name"
    
    # Add more detail for Linux distros
    if test "$os_name" = "Linux"; and test -f /etc/os-release
        set -l distro (grep -oP '^ID=\K.*' /etc/os-release 2>/dev/null | string trim -c '"')
        if test -n "$distro"
            set os_info "$os_name ($distro)"
        end
    end
    
    echo "$os_info"
end

# Detect project type from files in current directory
function _nanogpt_project_context
    set -l project_types
    
    test -f "package.json"; and set -a project_types "Node.js"
    test -f "Cargo.toml"; and set -a project_types "Rust"
    test -f "go.mod"; and set -a project_types "Go"
    if test -f "requirements.txt"; or test -f "pyproject.toml"; or test -f "setup.py"
        set -a project_types "Python"
    end
    test -f "Gemfile"; and set -a project_types "Ruby"
    test -f "composer.json"; and set -a project_types "PHP"
    if test -f "pom.xml"; or test -f "build.gradle"
        set -a project_types "Java"
    end
    test -f "Makefile"; and set -a project_types "Make"
    test -f "CMakeLists.txt"; and set -a project_types "CMake"
    if test -f "docker-compose.yml"; or test -f "docker-compose.yaml"
        set -a project_types "Docker Compose"
    end
    test -f "Dockerfile"; and set -a project_types "Docker"
    
    if test (count $project_types) -gt 0
        echo (string join ", " $project_types)
    end
end

# Get recent command history
function _nanogpt_history_context
    # Get last 5 commands
    history | head -n 5 | string join "; "
end

# Call the NanoGPT API
function _nanogpt_call
    set -l prompt $argv[1]
    
    if test -z "$FISH_NANOGPT_API_KEY"
        echo "Error: API key not configured. Edit $FISH_NANOGPT_CONFIG_FILE" >&2
        return 1
    end
    
    # Gather context about current environment
    set -l cwd (pwd)
    set -l files (ls -1 2>/dev/null | head -50 | string join ", ")
    set -l git_info (_nanogpt_git_context)
    set -l os_info (_nanogpt_os_context)
    set -l project_info (_nanogpt_project_context)
    set -l history_info (_nanogpt_history_context)
    
    set -l system_prompt "You are a shell command generator. Output ONLY the shell command(s), nothing else - no explanations, no markdown, no code blocks. Use && for multiple commands. IMPORTANT: You will be given the current directory and list of files. Use the EXACT file and folder names provided - do not guess or modify them. If a file is named 'zsh-nanogpt' use exactly that, not 'zsh/nanogpt'."
    
    set -l context_prompt "OS: $os_info | Current directory: $cwd | Files here: $files"
    test -n "$project_info"; and set context_prompt "$context_prompt | Project type: $project_info"
    test -n "$git_info"; and set context_prompt "$context_prompt | $git_info"
    test -n "$history_info"; and set context_prompt "$context_prompt | Recent commands: $history_info"
    set context_prompt "$context_prompt | Request: $prompt"
    
    # Clean JSON for payload (basic checks, jq would be better but trying to be dependency-lite if possible)
    # Using python or python3 for proper JSON escaping if available is safer than manual string replacement
    # But let's stick to simple replacement for now similar to original script, but fish's string escape
    
    # Manual escaping for JSON string
    set context_prompt (string replace -a '\\' '\\\\' "$context_prompt")
    set context_prompt (string replace -a '"' '\\"' "$context_prompt")
    set context_prompt (string replace -a \n '\\n' "$context_prompt")
    set context_prompt (string replace -a \t '\\t' "$context_prompt")
    
    set -l payload "{\"model\": \"$FISH_NANOGPT_MODEL\", \"messages\": [{\"role\": \"system\", \"content\": \"$system_prompt\"}, {\"role\": \"user\", \"content\": \"$context_prompt\"}], \"temperature\": 0.3, \"max_tokens\": 500}"
    
    set -l response (curl -s -X POST "$FISH_NANOGPT_API_URL" \
        --max-time "$FISH_NANOGPT_TIMEOUT" \
        -H "Authorization: Bearer $FISH_NANOGPT_API_KEY" \
        -H "Content-Type: application/json" \
        -d "$payload" 2>&1)
    
    set -l curl_exit $status
    if test $curl_exit -eq 28
        echo "Error: API request timed out after $FISH_NANOGPT_TIMEOUT"s >&2
        return 1
    else if test $curl_exit -ne 0
        echo "Error: Failed to connect to API" >&2
        return 1
    end
    
    # Check for error in response
    if string match -q '*"error"*' "$response"
        set -l error (echo "$response" | grep -o '"error"[[:space:]]*:[[:space:]]*{[^}]*}' | head -1)
        if test -n "$error"
            echo "API Error: $error" >&2
            return 1
        end
    end
    
    # Extract content
    set -l content
    if type -q jq
        set content (echo "$response" | jq -r '.choices[0].message.content // empty' 2>/dev/null)
    else
        # Basic extraction
        set content (echo "$response" | grep -o '"content"[[:space:]]*:[[:space:]]*"[^"]*"' | tail -1 | sed 's/.*"content"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
    end
    
    if test -z "$content"
        echo "Error: Could not parse API response" >&2
        # echo "Response: $response" >&2
        return 1
    end
    
    # Clean up content
    set content (echo "$content" | sed 's/^```[a-z]*$//' | sed 's/^```$//' | sed '/^$/d' | string trim)
    
    echo "$content"
end

# Key binding for Enter
function _nanogpt_on_enter
    set -l cmd (commandline)
    
    # Check if command starts with "# "
    if string match -q "# *" -- "$cmd"
        set -l prompt (string sub -s 3 -- "$cmd")
        
        if test -z "$prompt"
             commandline -f execute
             return
        end
        
        echo
        echo -n "Thinking..."
        
        # Call API
        set -l result (_nanogpt_call "$prompt")
        set -l exit_code $status
        
        # Clear thinking line
        # \r to beginning, \033[K to clear line
        printf "\r\033[K"
        
        if test $exit_code -ne 0
            echo "Interpreting: $prompt"
            echo "$result" # Error message
            commandline -r ""
            commandline -f repaint
            return 1
        end
        
        echo "Interpreting: $prompt"
        
        # Dangerous check
        if _nanogpt_check_dangerous "$result"
            echo "Command: $result"
            echo
            echo "WARNING: This command appears dangerous!"
            read -P "Are you SURE you want to execute? [yes/N] " -l danger_confirm
            if test "$danger_confirm" != "yes"
                echo "Cancelled."
                commandline -r ""
                commandline -f repaint
                return 0
            end
        else
            echo "Command: $result"
        end
        
        # Confirmation
        if test "$FISH_NANOGPT_CONFIRM" = "true"
            read -P "[y]es / [n]o / [e]dit > " -n 1 -l confirm
            echo # Newline after read
            
            switch "$confirm"
                case y Y
                    # Execute
                case e E
                    commandline -r "$result"
                    return 0
                case '*'
                    echo "Cancelled."
                    commandline -r ""
                    commandline -f repaint
                    return 0
            end
        end
        
        # Add to history
        # history add -- "$result"

        
        echo "Executing..."
        echo
        commandline -r "$result"
        commandline -f execute
    else
        commandline -f execute
    end
end

# Initialize
_nanogpt_init_config
_nanogpt_load_config

# Bind Enter key
# We need to bind to \r and maybe \n depending on terminal
bind \r _nanogpt_on_enter
bind \n _nanogpt_on_enter

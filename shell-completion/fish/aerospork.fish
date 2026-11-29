function _aerospork_63
    set 1 $argv[1]
    true
end

function _aerospork_59
    set 1 $argv[1]
    aerospork list-apps --format '%{app-bundle-id}%{tab}%{app-name}'
end

function _aerospork_39
    set 1 $argv[1]
    aerospork list-apps --format '%{app-pid}%{tab}%{app-name}'
end

function _aerospork_25
    set 1 $argv[1]
    aerospork config --get mode --keys | xargs -I{} aerospork config --get mode.{}.binding --keys
end

function _aerospork_31
    set 1 $argv[1]
    aerospork config --get mode --keys
end

function _aerospork_62
    set 1 $argv[1]
    aerospork list-windows --all --format '%{window-id}%{tab}%{app-name} - %{window-title}'
end

function _aerospork_44
    set 1 $argv[1]
    aerospork list-monitors --format '%{monitor-id}%{tab}%{monitor-name}'
end

function _aerospork_58
    set 1 $argv[1]
    aerospork list-workspaces --all
end

function _aerospork_2
    set 1 $argv[1]
    aerospork config --major-keys
end

function _aerospork_subword_cmd_0
    true
end

function _aerospork_subword_1
    set mode $argv[1]
    set word $argv[2]

    set --local literals "-" "+"

    set --local descriptions

    set --local literal_transitions
    set literal_transitions[1] "set inputs 1 2; set tos 2 2"

    set --local match_anything_transitions_from 1 2
    set --local match_anything_transitions_to 3 3

    set --local state 1
    set --local char_index 1
    set --local matched 0
    while true
        if test $char_index -gt (string length -- "$word")
            set matched 1
            break
        end

        set --local subword (string sub --start=$char_index -- "$word")

        if set --query literal_transitions[$state] && test -n $literal_transitions[$state]
            set --local --erase inputs
            set --local --erase tos
            eval $literal_transitions[$state]

            set --local literal_matched 0
            for literal_id in (seq 1 (count $literals))
                set --local literal $literals[$literal_id]
                set --local literal_len (string length -- "$literal")
                set --local subword_slice (string sub --end=$literal_len -- "$subword")
                if test $subword_slice = $literal
                    set --local index (contains --index -- $literal_id $inputs)
                    set state $tos[$index]
                    set char_index (math $char_index + $literal_len)
                    set literal_matched 1
                    break
                end
            end
            if test $literal_matched -ne 0
                continue
            end
        end

        if set --query match_anything_transitions_from[$state] && test -n $match_anything_transitions_from[$state]
            set --local index (contains --index -- $state $match_anything_transitions_from)
            set state $match_anything_transitions_to[$index]
            set --local matched 1
            break
        end

        break
    end

    if test $mode = matches
        return (math 1 - $matched)
    end


    set --local unmatched_suffix (string sub --start=$char_index -- $word)

    set --local matched_prefix
    if test $char_index -eq 1
        set matched_prefix ""
    else
        set matched_prefix (string sub --end=(math $char_index - 1) -- "$word")
    end
    if set --query literal_transitions[$state] && test -n $literal_transitions[$state]
        set --local --erase inputs
        set --local --erase tos
        eval $literal_transitions[$state]
        for literal_id in $inputs
            set --local unmatched_suffix_len (string length -- $unmatched_suffix)
            if test $unmatched_suffix_len -gt 0
                set --local literal $literals[$literal_id]
                set --local slice (string sub --end=$unmatched_suffix_len -- $literal)
                if test "$slice" != "$unmatched_suffix"
                    continue
                end
            end
            if test -n $descriptions[$literal_id]
                printf '%s%s\t%s\n' $matched_prefix $literals[$literal_id] $descriptions[$literal_id]
            else
                printf '%s%s\n' $matched_prefix $literals[$literal_id]
            end
        end
    end

    set command_states 1 2
    set command_ids 0 0
    if contains $state $command_states
        set --local index (contains --index $state $command_states)
        set --local function_id $command_ids[$index]
        set --local function_name _aerospork_subword_cmd_$function_id
        set --local --erase inputs
        set --local --erase tos
        $function_name "$matched_prefix" | while read --local line
            printf '%s%s\n' $matched_prefix $line
        end
    end

    return 0
end


function _aerospork
    set COMP_LINE (commandline --cut-at-cursor)

    set COMP_WORDS
    echo $COMP_LINE | read --tokenize --array COMP_WORDS
    if string match --quiet --regex '.*\s$' $COMP_LINE
        set COMP_CWORD (math (count $COMP_WORDS) + 1)
    else
        set COMP_CWORD (count $COMP_WORDS)
    end

    set --local literals "move-mouse" "--count" "mode-changed" "-v" "smart" "macos-native-fullscreen" "mute-toggle" "height" "toggle" "all-monitors-outer-frame" "h_accordion" "all" "--window-id" "monitor-force-center" "list-apps" "flatten-workspace-tree" "mode" "width" "summon-workspace" "focus-back-and-forth" "list-monitors" "h_tiles" "prev" "window-force-center" "trigger-binding" "-h" "move-node-to-workspace" "wrap-around-the-workspace" "enable" "focused-monitor-changed" "--ignore-floating" "--visible" "close-all-windows-but-current" "--help" "--macos-native-hidden" "scratchpad" "off" "move-workspace-to-monitor" "--boundaries" "set" "workspace-back-and-forth" "--quit-if-last-window" "window-lazy-center" "workspace" "--major-keys" "accordion" "--focused" "tiling" "--app-bundle-id" "--scratchpad" "--mouse" "balance-sizes" "opposite" "sticky" "on" "--auto-back-and-forth" "--version" "--json" "join-with" "reload-config" "--workspace" "floating" "--swap-focus" "--mode" "window-layout-changed" "--boundaries-action" "resize" "visible" "close" "up" "layout" "--fail-if-noop" "--tree" "fail" "list-exec-env-vars" "--focus-follows-window" "split" "--monitor" "--pid" "mute-on" "v_tiles" "monitor-lazy-center" "--keys" "wrap-around-all-monitors" "--wrap-around" "subscribe" "horizontal" "create-implicit-container" "config" "--no-outer-gaps" "focused" "mute-off" "--all-keys" "--show-secrets" "move-node-to-scratchpad" "workspace-windows-changed" "--all" "left" "right" "swap" "--config-path" "--get" "--empty" "tiles" "--no-gui" "dfs-next" "smart-opposite" "--format" "list-modes" "focus-changed" "--dry-run" "window-detected" "move-node-to-monitor" "dfs-prev" "move" "focus" "down" "list-workspaces" "volume" "no" "stop" "debug-windows" "macos-native-minimize" "list-windows" "mouse" "next" "--dfs-index" "open-settings" "fullscreen" "focus-monitor" "focused-workspace-changed" "--current" "v_accordion" "vertical"

    set --local descriptions

    set --local literal_transitions
    set literal_transitions[1] "set inputs 1 4 59 36 60 95 38 6 41 67 100 69 109 15 44 71 75 16 113 17 21 77 20 115 116 19 25 26 118 27 119 122 123 124 29 86 52 89 54 128 33 57 129 34 130; set tos 119 40 97 126 80 76 112 73 40 127 128 129 101 44 130 23 90 10 131 132 87 116 40 72 29 122 63 40 133 134 92 39 50 118 135 136 10 105 73 40 91 40 17 40 137"
    set literal_transitions[2] "set inputs 79 2 61 108 47 97 49 50 78 58; set tos 3 4 5 6 7 7 8 4 9 4"
    set literal_transitions[4] "set inputs 79 2 61 108 49 50 58 78; set tos 3 4 5 6 8 4 4 9"
    set literal_transitions[5] "set inputs 91 68; set tos 62 62"
    set literal_transitions[7] "set inputs 108 2 58; set tos 35 40 40"
    set literal_transitions[9] "set inputs 12 125 91; set tos 70 70 70"
    set literal_transitions[10] "set inputs 61; set tos 11"
    set literal_transitions[13] "set inputs 13 63 85; set tos 12 13 13"
    set literal_transitions[14] "set inputs 32 2 120 103 108 58; set tos 14 15 15 14 16 15"
    set literal_transitions[15] "set inputs 32 2 103 108 58; set tos 14 15 14 16 15"
    set literal_transitions[17] "set inputs 90 72 13 37 55; set tos 18 19 20 21 22"
    set literal_transitions[18] "set inputs 90 72 13 55; set tos 18 94 95 22"
    set literal_transitions[19] "set inputs 90 72 13 37 55; set tos 94 94 99 21 22"
    set literal_transitions[21] "set inputs 13 72; set tos 30 40"
    set literal_transitions[22] "set inputs 13 90 72; set tos 121 22 22"
    set literal_transitions[23] "set inputs 11 104 13 22 62 87 48 81 46 133 134; set tos 24 24 25 24 24 24 24 24 24 24 24"
    set literal_transitions[24] "set inputs 11 22 62 87 104 48 81 46 133 134; set tos 24 24 24 24 24 24 24 24 24 24"
    set literal_transitions[27] "set inputs 32 2 103 108 58 78; set tos 110 27 110 26 27 111"
    set literal_transitions[28] "set inputs 85 76; set tos 28 28"
    set literal_transitions[29] "set inputs 13 117 31 70 39 66 98 99 127; set tos 30 31 32 31 33 34 31 31 35"
    set literal_transitions[31] "set inputs 39 66 31; set tos 146 41 31"
    set literal_transitions[32] "set inputs 39 66 98 99 117 31 70; set tos 33 34 31 31 31 32 31"
    set literal_transitions[33] "set inputs 10 44; set tos 32 32"
    set literal_transitions[34] "set inputs 121 28 74 84; set tos 32 32 32 32"
    set literal_transitions[36] "set inputs 126 117 61 23 70 98 99 85; set tos 37 37 38 37 37 37 37 36"
    set literal_transitions[37] "set inputs 61 85; set tos 42 37"
    set literal_transitions[39] "set inputs 13 73; set tos 30 40"
    set literal_transitions[41] "set inputs 121 28 74 84; set tos 31 31 31 31"
    set literal_transitions[44] "set inputs 2 108 58 35; set tos 44 43 44 96"
    set literal_transitions[46] "set inputs 13 39 66; set tos 45 56 120"
    set literal_transitions[47] "set inputs 58 102 83; set tos 47 48 47"
    set literal_transitions[50] "set inputs 13; set tos 30"
    set literal_transitions[51] "set inputs 3 110 96 112 131 30 65; set tos 51 51 51 51 51 51 51"
    set literal_transitions[52] "set inputs 85; set tos 40"
    set literal_transitions[54] "set inputs 13 72 76; set tos 53 54 54"
    set literal_transitions[55] "set inputs 23 126; set tos 52 52"
    set literal_transitions[56] "set inputs 10 44; set tos 46 46"
    set literal_transitions[57] "set inputs 72 13 76; set tos 57 59 57"
    set literal_transitions[58] "set inputs 72 13 76; set tos 54 53 54"
    set literal_transitions[61] "set inputs 72 13 76; set tos 61 60 61"
    set literal_transitions[62] "set inputs 79 2 58 68 61 108 49 50 78 91; set tos 3 4 4 62 5 6 8 4 9 62"
    set literal_transitions[63] "set inputs 64; set tos 65"
    set literal_transitions[64] "set inputs 64; set tos 132"
    set literal_transitions[66] "set inputs 12 2 125 103 108 32 58 91; set tos 66 15 66 14 16 14 15 66"
    set literal_transitions[67] "set inputs 18 5 8 107; set tos 49 49 49 49"
    set literal_transitions[70] "set inputs 12 2 79 125 61 108 58 49 50 78 91; set tos 70 4 3 70 5 6 4 8 4 9 70"
    set literal_transitions[71] "set inputs 10 44; set tos 72 72"
    set literal_transitions[72] "set inputs 39 66 98 99 13 117 70; set tos 71 102 46 46 103 46 46"
    set literal_transitions[73] "set inputs 72 13 37 55; set tos 74 75 76 76"
    set literal_transitions[74] "set inputs 72 13 37 55; set tos 74 104 76 76"
    set literal_transitions[76] "set inputs 13 72; set tos 83 76"
    set literal_transitions[77] "set inputs 126 13 23 117 70 98 99 85 76; set tos 78 79 78 78 78 78 78 77 77"
    set literal_transitions[78] "set inputs 13 85 76; set tos 109 78 78"
    set literal_transitions[80] "set inputs 105 111; set tos 80 80"
    set literal_transitions[81] "set inputs 82 43 14 24; set tos 82 82 82 82"
    set literal_transitions[82] "set inputs 72; set tos 40"
    set literal_transitions[85] "set inputs 98 99 126 117 23 70; set tos 52 52 52 52 52 52"
    set literal_transitions[87] "set inputs 2 108 58 51 47; set tos 87 88 87 89 89"
    set literal_transitions[89] "set inputs 120 2 108 58 51 47; set tos 87 87 88 87 89 89"
    set literal_transitions[90] "set inputs 94; set tos 40"
    set literal_transitions[91] "set inputs 42; set tos 40"
    set literal_transitions[92] "set inputs 70 40 7 80 117 92; set tos 40 35 40 40 40 40"
    set literal_transitions[93] "set inputs 90 72 13 37 55; set tos 18 94 95 21 22"
    set literal_transitions[94] "set inputs 90 72 13 55; set tos 94 94 99 22"
    set literal_transitions[96] "set inputs 120 2 108 58 35; set tos 44 44 43 44 96"
    set literal_transitions[97] "set inputs 98 99 13 117 70; set tos 40 40 98 40 40"
    set literal_transitions[100] "set inputs 11 22 62 87 104 48 81 46 133 134; set tos 24 24 24 24 24 24 24 24 24 24"
    set literal_transitions[101] "set inputs 132 58; set tos 101 101"
    set literal_transitions[102] "set inputs 74 88 121; set tos 72 72 72"
    set literal_transitions[105] "set inputs 93 45 83 58 102 101; set tos 40 40 47 47 48 40"
    set literal_transitions[107] "set inputs 126 61 23 117 70 98 99 85; set tos 37 38 37 37 37 37 37 36"
    set literal_transitions[108] "set inputs 61; set tos 11"
    set literal_transitions[110] "set inputs 32 2 120 103 108 58 78; set tos 110 27 27 110 26 27 111"
    set literal_transitions[111] "set inputs 12 125 91; set tos 66 66 66"
    set literal_transitions[112] "set inputs 126 61 23 117 70 98 99 85; set tos 37 113 37 37 37 37 37 36"
    set literal_transitions[114] "set inputs 72 13 37 55; set tos 74 104 76 76"
    set literal_transitions[115] "set inputs 98 99 117 70; set tos 40 40 40 40"
    set literal_transitions[116] "set inputs 53 13 87 134; set tos 50 117 50 50"
    set literal_transitions[118] "set inputs 79 2 61 108 47 97 49 50 78 58; set tos 3 2 5 69 7 7 8 4 9 2"
    set literal_transitions[119] "set inputs 72 43 14 24 82; set tos 81 82 82 82 82"
    set literal_transitions[120] "set inputs 74 88 121; set tos 46 46 46"
    set literal_transitions[122] "set inputs 72; set tos 86"
    set literal_transitions[124] "set inputs 2 103 108 47 32 97 58 78; set tos 27 110 26 7 110 7 27 111"
    set literal_transitions[125] "set inputs 126 23 85 76; set tos 28 28 125 125"
    set literal_transitions[126] "set inputs 49; set tos 106"
    set literal_transitions[127] "set inputs 18 5 8 13 107; set tos 49 49 49 84 49"
    set literal_transitions[128] "set inputs 117 13 106 63 70 98 99 85 114; set tos 13 142 13 128 13 13 13 128 13"
    set literal_transitions[129] "set inputs 13 42; set tos 145 129"
    set literal_transitions[130] "set inputs 56 72 126 23 85; set tos 144 144 52 52 55"
    set literal_transitions[131] "set inputs 126 13 23 117 70 98 99 72 85 76; set tos 78 143 78 78 78 78 78 57 77 131"
    set literal_transitions[133] "set inputs 2 103 108 47 32 97 58 78; set tos 124 110 123 7 110 7 124 111"
    set literal_transitions[134] "set inputs 76 72 126 13 85 23; set tos 134 61 28 60 125 28"
    set literal_transitions[135] "set inputs 72 37 9 55; set tos 140 82 40 82"
    set literal_transitions[136] "set inputs 3 96 65 97 110 112 131 30; set tos 51 51 51 40 51 51 51 51"
    set literal_transitions[137] "set inputs 126 117 23 70 98 99 85; set tos 52 52 52 52 52 52 85"
    set literal_transitions[138] "set inputs 56 72; set tos 138 138"
    set literal_transitions[139] "set inputs 87 134 53; set tos 50 50 50"
    set literal_transitions[140] "set inputs 37 55; set tos 82 82"
    set literal_transitions[144] "set inputs 56 72; set tos 144 144"
    set literal_transitions[146] "set inputs 10 44; set tos 31 31"
    set literal_transitions[147] "set inputs 58 83; set tos 147 147"

    set --local match_anything_transitions_from 112 48 131 122 79 66 99 88 123 11 106 86 83 5 45 143 142 43 25 65 60 6 68 20 63 111 69 108 103 38 132 16 145 70 26 53 95 109 3 58 61 137 117 9 144 59 42 130 104 107 62 84 98 113 121 30 75 134 8 35 57 12 141
    set --local match_anything_transitions_to 108 147 58 82 77 66 94 87 124 40 40 82 76 62 46 131 128 44 100 68 61 4 40 93 64 66 2 108 72 36 40 15 129 70 27 54 18 78 4 58 54 141 139 70 138 57 37 138 74 108 62 67 115 107 22 40 114 54 4 40 58 13 141
    set subword_transitions[49] "set subword_ids 1; set tos 50"

    set --local state 1
    set --local word_index 2
    while test $word_index -lt $COMP_CWORD
        set --local -- word $COMP_WORDS[$word_index]

        if set --query literal_transitions[$state] && test -n $literal_transitions[$state]
            set --local --erase inputs
            set --local --erase tos
            eval $literal_transitions[$state]

            if contains -- $word $literals
                set --local literal_matched 0
                for literal_id in (seq 1 (count $literals))
                    if test $literals[$literal_id] = $word
                        set --local index (contains --index -- $literal_id $inputs)
                        set state $tos[$index]
                        set word_index (math $word_index + 1)
                        set literal_matched 1
                        break
                    end
                end
                if test $literal_matched -ne 0
                    continue
                end
            end
        end

        if set --query subword_transitions[$state] && test -n $subword_transitions[$state]
            set --local --erase subword_ids
            set --local --erase tos
            eval $subword_transitions[$state]

            set --local subword_matched 0
            for subword_id in $subword_ids
                if _aerospork_subword_$subword_id matches "$word"
                    set subword_matched 1
                    set state $tos[$subword_id]
                    set word_index (math $word_index + 1)
                    break
                end
            end
            if test $subword_matched -ne 0
                continue
            end
        end

        if set --query match_anything_transitions_from[$state] && test -n $match_anything_transitions_from[$state]
            set --local index (contains --index -- $state $match_anything_transitions_from)
            set state $match_anything_transitions_to[$index]
            set word_index (math $word_index + 1)
            continue
        end

        return 1
    end

    if set --query literal_transitions[$state] && test -n $literal_transitions[$state]
        set --local --erase inputs
        set --local --erase tos
        eval $literal_transitions[$state]
        for literal_id in $inputs
            if test -n $descriptions[$literal_id]
                printf '%s\t%s\n' $literals[$literal_id] $descriptions[$literal_id]
            else
                printf '%s\n' $literals[$literal_id]
            end
        end
    end


    if set --query subword_transitions[$state] && test -n $subword_transitions[$state]
        set --local --erase subword_ids
        set --local --erase tos
        eval $subword_transitions[$state]

        for subword_id in $subword_ids
            set --local function_name _aerospork_subword_$subword_id
            $function_name complete "$COMP_WORDS[$COMP_CWORD]"
        end
    end

    set command_states 16 145 70 112 26 109 53 95 3 48 58 61 137 117 131 9 122 144 79 66 99 88 59 123 42 11 106 86 83 130 5 104 62 107 84 45 143 142 43 25 98 113 121 30 75 134 8 65 60 35 6 68 20 57 63 12 111 69 108 103 38 141 132
    set command_ids 63 62 44 63 63 62 62 62 39 2 63 58 63 62 63 44 58 58 62 44 62 63 62 63 58 58 59 58 62 58 58 62 58 63 62 62 62 62 63 62 62 58 62 62 62 58 59 31 62 63 63 25 62 63 25 62 44 63 63 62 58 63 31
    if contains $state $command_states
        set --local index (contains --index $state $command_states)
        set --local function_id $command_ids[$index]
        set --local function_name _aerospork_$function_id
        set --local --erase inputs
        set --local --erase tos
        $function_name "$COMP_WORDS[$COMP_CWORD]"
    end

    return 0
end

complete --command aerospork --no-files --arguments "(_aerospork)"

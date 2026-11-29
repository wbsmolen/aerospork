function _aerospork_62
    set 1 $argv[1]
    true
end

function _aerospork_11
    set 1 $argv[1]
    aerospork list-apps --format '%{app-pid}%{tab}%{app-name}'
end

function _aerospork_33
    set 1 $argv[1]
    aerospork list-apps --format '%{app-bundle-id}%{tab}%{app-name}'
end

function _aerospork_43
    set 1 $argv[1]
    aerospork config --get mode --keys | xargs -I{} aerospork config --get mode.{}.binding --keys
end

function _aerospork_39
    set 1 $argv[1]
    aerospork config --get mode --keys
end

function _aerospork_60
    set 1 $argv[1]
    aerospork list-windows --all --format '%{window-id}%{tab}%{app-name} - %{window-title}'
end

function _aerospork_63
    set 1 $argv[1]
    aerospork list-monitors --format '%{monitor-id}%{tab}%{monitor-name}'
end

function _aerospork_61
    set 1 $argv[1]
    aerospork list-workspaces --all
end

function _aerospork_57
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

    set --local literals "move-mouse" "--count" "mode-changed" "-v" "smart" "macos-native-fullscreen" "mute-toggle" "height" "toggle" "all-monitors-outer-frame" "h_accordion" "all" "--window-id" "monitor-force-center" "list-apps" "flatten-workspace-tree" "mode" "width" "summon-workspace" "focus-back-and-forth" "list-monitors" "h_tiles" "prev" "window-force-center" "trigger-binding" "-h" "move-node-to-workspace" "wrap-around-the-workspace" "enable" "focused-monitor-changed" "--ignore-floating" "--visible" "close-all-windows-but-current" "--help" "--macos-native-hidden" "scratchpad" "off" "move-workspace-to-monitor" "--boundaries" "set" "workspace-back-and-forth" "--quit-if-last-window" "window-lazy-center" "workspace" "--major-keys" "accordion" "--focused" "tiling" "--app-bundle-id" "--scratchpad" "--mouse" "balance-sizes" "opposite" "sticky" "on" "--auto-back-and-forth" "--version" "--json" "join-with" "reload-config" "--workspace" "floating" "--swap-focus" "--mode" "window-layout-changed" "--boundaries-action" "debug-log" "resize" "visible" "close" "up" "layout" "--fail-if-noop" "--tree" "fail" "list-exec-env-vars" "--focus-follows-window" "split" "--monitor" "--pid" "mute-on" "v_tiles" "monitor-lazy-center" "--keys" "wrap-around-all-monitors" "--wrap-around" "subscribe" "horizontal" "create-implicit-container" "config" "--no-outer-gaps" "focused" "mute-off" "--all-keys" "--show-secrets" "move-node-to-scratchpad" "workspace-windows-changed" "--all" "left" "right" "swap" "--config-path" "--get" "--empty" "tiles" "--no-gui" "dfs-next" "smart-opposite" "--format" "list-modes" "focus-changed" "--dry-run" "window-detected" "move-node-to-monitor" "dfs-prev" "move" "focus" "down" "list-workspaces" "volume" "no" "stop" "debug-windows" "macos-native-minimize" "list-windows" "mouse" "next" "--dfs-index" "open-settings" "fullscreen" "focus-monitor" "focused-workspace-changed" "--current" "v_accordion" "vertical"

    set --local descriptions

    set --local literal_transitions
    set literal_transitions[1] "set inputs 1 4 59 36 60 96 38 67 6 41 68 101 70 110 15 44 72 76 16 114 17 21 78 20 116 117 19 25 26 119 27 120 123 124 125 29 87 52 90 54 129 33 57 130 34 131; set tos 119 31 95 126 70 5 111 127 67 31 128 36 19 129 91 130 79 131 2 99 132 82 133 31 25 134 121 59 31 86 135 30 107 76 10 136 103 2 72 67 31 85 31 137 31 138"
    set literal_transitions[2] "set inputs 61; set tos 3"
    set literal_transitions[5] "set inputs 13 73; set tos 4 5"
    set literal_transitions[6] "set inputs 13 73 77; set tos 7 6 6"
    set literal_transitions[9] "set inputs 32 2 104 109 58; set tos 58 9 58 8 9"
    set literal_transitions[10] "set inputs 80 2 61 109 47 98 49 50 79 58; set tos 11 12 13 14 15 15 16 17 18 12"
    set literal_transitions[12] "set inputs 80 2 61 109 47 98 49 50 79 58; set tos 11 17 13 50 15 15 16 17 18 17"
    set literal_transitions[13] "set inputs 92 69; set tos 77 77"
    set literal_transitions[15] "set inputs 109 2 58; set tos 32 31 31"
    set literal_transitions[17] "set inputs 80 2 61 109 49 50 58 79; set tos 11 17 13 50 16 17 17 18"
    set literal_transitions[18] "set inputs 12 126 92; set tos 49 49 49"
    set literal_transitions[19] "set inputs 13 42; set tos 20 19"
    set literal_transitions[21] "set inputs 39 66 99 100 118 31 71; set tos 22 23 24 24 24 21 24"
    set literal_transitions[22] "set inputs 10 44; set tos 21 21"
    set literal_transitions[23] "set inputs 122 28 75 85; set tos 21 21 21 21"
    set literal_transitions[24] "set inputs 39 66 31; set tos 97 117 24"
    set literal_transitions[25] "set inputs 39 66 99 100 13 118 71; set tos 26 27 28 28 29 28 28"
    set literal_transitions[26] "set inputs 10 44; set tos 25 25"
    set literal_transitions[27] "set inputs 75 89 122; set tos 25 25 25"
    set literal_transitions[28] "set inputs 13 39 66; set tos 64 144 105"
    set literal_transitions[30] "set inputs 71 40 7 81 118 93; set tos 31 32 31 31 31 31"
    set literal_transitions[34] "set inputs 13 86 77; set tos 33 34 34"
    set literal_transitions[36] "set inputs 118 13 107 63 71 99 100 86 115; set tos 98 35 98 36 98 98 98 36 98"
    set literal_transitions[37] "set inputs 56 73; set tos 37 37"
    set literal_transitions[38] "set inputs 58 84; set tos 38 38"
    set literal_transitions[40] "set inputs 2 104 109 47 32 98 58 79; set tos 41 42 43 15 42 15 41 44"
    set literal_transitions[41] "set inputs 32 2 104 109 58 79; set tos 42 41 42 43 41 44"
    set literal_transitions[42] "set inputs 32 2 121 104 109 58 79; set tos 42 41 41 42 43 41 44"
    set literal_transitions[44] "set inputs 12 126 92; set tos 115 115 115"
    set literal_transitions[46] "set inputs 13 91 73; set tos 45 46 46"
    set literal_transitions[47] "set inputs 91 73 13 55; set tos 47 47 48 46"
    set literal_transitions[49] "set inputs 12 2 80 126 61 109 58 49 50 79 92; set tos 49 17 11 49 13 50 17 16 17 18 49"
    set literal_transitions[52] "set inputs 88 135 53; set tos 76 76 76"
    set literal_transitions[53] "set inputs 61 86; set tos 54 53"
    set literal_transitions[57] "set inputs 73; set tos 31"
    set literal_transitions[58] "set inputs 32 2 121 104 109 58; set tos 58 9 9 58 8 9"
    set literal_transitions[59] "set inputs 64; set tos 61"
    set literal_transitions[60] "set inputs 64; set tos 132"
    set literal_transitions[63] "set inputs 127 13 23 118 71 99 100 86 77; set tos 34 62 34 34 34 34 34 63 63"
    set literal_transitions[65] "set inputs 23 127; set tos 66 66"
    set literal_transitions[66] "set inputs 86; set tos 31"
    set literal_transitions[67] "set inputs 73 13 37 55; set tos 68 69 5 5"
    set literal_transitions[68] "set inputs 73 13 37 55; set tos 68 106 5 5"
    set literal_transitions[70] "set inputs 106 112; set tos 70 70"
    set literal_transitions[71] "set inputs 83 43 14 24; set tos 57 57 57 57"
    set literal_transitions[72] "set inputs 94 45 84 58 103 102; set tos 31 31 73 73 74 31"
    set literal_transitions[73] "set inputs 58 103 84; set tos 73 74 73"
    set literal_transitions[75] "set inputs 56 73; set tos 75 75"
    set literal_transitions[76] "set inputs 13; set tos 56"
    set literal_transitions[77] "set inputs 80 2 58 69 61 109 49 50 79 92; set tos 11 17 17 77 13 50 16 17 18 77"
    set literal_transitions[78] "set inputs 37 55; set tos 57 57"
    set literal_transitions[79] "set inputs 11 105 13 22 62 88 48 82 46 134 135; set tos 80 80 81 80 80 80 80 80 80 80 80"
    set literal_transitions[80] "set inputs 11 22 62 88 105 48 82 46 134 135; set tos 80 80 80 80 80 80 80 80 80 80"
    set literal_transitions[82] "set inputs 2 109 58 51 47; set tos 82 83 82 84 84"
    set literal_transitions[84] "set inputs 121 2 109 58 51 47; set tos 82 82 83 82 84 84"
    set literal_transitions[85] "set inputs 42; set tos 31"
    set literal_transitions[86] "set inputs 2 104 109 47 32 98 58 79; set tos 40 42 39 15 42 15 40 44"
    set literal_transitions[88] "set inputs 91 73 13 55; set tos 88 47 87 46"
    set literal_transitions[90] "set inputs 18 5 8 108; set tos 108 108 108 108"
    set literal_transitions[91] "set inputs 2 109 58 35; set tos 91 92 91 93"
    set literal_transitions[93] "set inputs 121 2 109 58 35; set tos 91 91 92 91 93"
    set literal_transitions[95] "set inputs 99 100 13 118 71; set tos 31 31 96 31 31"
    set literal_transitions[97] "set inputs 10 44; set tos 24 24"
    set literal_transitions[98] "set inputs 13 63 86; set tos 140 98 98"
    set literal_transitions[99] "set inputs 127 13 23 118 71 99 100 73 86 77; set tos 34 101 34 34 34 34 34 102 63 99"
    set literal_transitions[100] "set inputs 73 13 77; set tos 6 7 6"
    set literal_transitions[102] "set inputs 73 13 77; set tos 102 120 102"
    set literal_transitions[103] "set inputs 3 97 65 98 111 113 132 30; set tos 104 104 104 31 104 104 104 104"
    set literal_transitions[104] "set inputs 3 111 97 113 132 30 65; set tos 104 104 104 104 104 104 104"
    set literal_transitions[105] "set inputs 75 89 122; set tos 28 28 28"
    set literal_transitions[107] "set inputs 13 74; set tos 56 31"
    set literal_transitions[110] "set inputs 127 61 23 118 71 99 100 86; set tos 53 123 53 53 53 53 53 113"
    set literal_transitions[111] "set inputs 127 61 23 118 71 99 100 86; set tos 53 109 53 53 53 53 53 113"
    set literal_transitions[112] "set inputs 61; set tos 3"
    set literal_transitions[113] "set inputs 127 118 61 23 71 99 100 86; set tos 53 53 123 53 53 53 53 113"
    set literal_transitions[114] "set inputs 99 100 127 118 23 71; set tos 66 66 66 66 66 66"
    set literal_transitions[115] "set inputs 12 2 126 104 109 32 58 92; set tos 115 9 115 58 8 58 9 115"
    set literal_transitions[116] "set inputs 73 13 37 55; set tos 68 106 5 5"
    set literal_transitions[117] "set inputs 122 28 75 85; set tos 24 24 24 24"
    set literal_transitions[118] "set inputs 11 22 62 88 105 48 82 46 134 135; set tos 80 80 80 80 80 80 80 80 80 80"
    set literal_transitions[119] "set inputs 73 43 14 24 83; set tos 71 57 57 57 57"
    set literal_transitions[121] "set inputs 73; set tos 122"
    set literal_transitions[124] "set inputs 73 13 77; set tos 124 125 124"
    set literal_transitions[126] "set inputs 49; set tos 55"
    set literal_transitions[127] "set inputs 37 9 55; set tos 31 31 31"
    set literal_transitions[128] "set inputs 18 5 8 13 108; set tos 108 108 108 89 108"
    set literal_transitions[129] "set inputs 133 58; set tos 129 129"
    set literal_transitions[130] "set inputs 56 73 127 23 86; set tos 75 75 66 66 65"
    set literal_transitions[131] "set inputs 95; set tos 31"
    set literal_transitions[133] "set inputs 53 13 88 135; set tos 76 51 76 76"
    set literal_transitions[134] "set inputs 13 118 31 71 39 66 99 100 128; set tos 56 24 21 24 22 23 24 24 32"
    set literal_transitions[135] "set inputs 77 73 127 13 86 23; set tos 135 124 146 125 148 146"
    set literal_transitions[136] "set inputs 73 37 9 55; set tos 78 57 31 57"
    set literal_transitions[137] "set inputs 91 73 13 37 55; set tos 88 141 142 143 46"
    set literal_transitions[138] "set inputs 127 118 23 71 99 100 86; set tos 66 66 66 66 66 66 114"
    set literal_transitions[139] "set inputs 99 100 118 71; set tos 31 31 31 31"
    set literal_transitions[141] "set inputs 91 73 13 37 55; set tos 47 47 48 143 46"
    set literal_transitions[143] "set inputs 13 73; set tos 56 31"
    set literal_transitions[144] "set inputs 10 44; set tos 28 28"
    set literal_transitions[146] "set inputs 86 77; set tos 146 146"
    set literal_transitions[147] "set inputs 91 73 13 37 55; set tos 88 47 87 143 46"
    set literal_transitions[148] "set inputs 127 23 86 77; set tos 146 146 148 148"

    set --local match_anything_transitions_from 54 7 112 48 125 122 44 96 99 123 11 106 83 29 45 142 43 14 20 101 56 94 33 111 69 140 132 89 16 145 64 50 55 109 39 3 124 138 61 51 77 135 59 4 92 102 49 130 120 100 18 62 81 32 121 75 74 8 35 87 13 110 115
    set --local match_anything_transitions_to 53 6 112 47 124 57 115 139 100 113 17 68 82 25 46 147 41 12 19 99 31 94 34 112 116 98 31 90 17 31 28 17 31 110 40 31 6 94 145 52 77 6 60 5 91 100 49 37 102 100 49 63 118 31 57 37 38 9 36 88 77 112 115
    set subword_transitions[108] "set subword_ids 1; set tos 76"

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

    set command_states 7 54 16 145 64 112 50 55 109 39 48 3 124 138 61 51 77 125 122 135 44 96 99 59 123 4 102 92 11 49 106 83 130 120 100 18 62 29 81 45 32 142 43 121 14 75 74 8 35 20 101 87 56 94 13 110 33 111 69 140 132 89 115
    set command_ids 60 61 33 43 60 62 62 33 61 62 60 61 61 62 39 60 61 60 61 61 63 60 62 43 61 60 62 62 11 63 60 62 61 60 62 63 60 60 60 60 62 60 62 61 62 61 57 62 60 60 60 60 60 62 61 62 60 62 60 60 39 60 63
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

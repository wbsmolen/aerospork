function _aerospork_59
    set 1 $argv[1]
    true
end

function _aerospork_20
    set 1 $argv[1]
    aerospork list-apps --format '%{app-bundle-id}%{tab}%{app-name}'
end

function _aerospork_57
    set 1 $argv[1]
    aerospork list-apps --format '%{app-pid}%{tab}%{app-name}'
end

function _aerospork_62
    set 1 $argv[1]
    aerospork config --get mode --keys | xargs -I{} aerospork config --get mode.{}.binding --keys
end

function _aerospork_18
    set 1 $argv[1]
    aerospork config --get mode --keys
end

function _aerospork_58
    set 1 $argv[1]
    aerospork list-windows --all --format '%{window-id}%{tab}%{app-name} - %{window-title}'
end

function _aerospork_52
    set 1 $argv[1]
    aerospork list-monitors --format '%{monitor-id}%{tab}%{monitor-name}'
end

function _aerospork_63
    set 1 $argv[1]
    aerospork list-workspaces --all
end

function _aerospork_41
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

    set --local literals "move-mouse" "--count" "mode-changed" "-v" "smart" "macos-native-fullscreen" "mute-toggle" "height" "toggle" "all-monitors-outer-frame" "h_accordion" "all" "--window-id" "monitor-force-center" "list-apps" "flatten-workspace-tree" "mode" "width" "summon-workspace" "focus-back-and-forth" "list-monitors" "h_tiles" "prev" "window-force-center" "trigger-binding" "-h" "move-node-to-workspace" "wrap-around-the-workspace" "enable" "focused-monitor-changed" "--ignore-floating" "--visible" "close-all-windows-but-current" "--help" "--macos-native-hidden" "scratchpad" "off" "move-workspace-to-monitor" "--boundaries" "set" "workspace-back-and-forth" "--quit-if-last-window" "window-lazy-center" "workspace" "--major-keys" "accordion" "--focused" "tiling" "--app-bundle-id" "--mouse" "balance-sizes" "opposite" "sticky" "on" "--auto-back-and-forth" "--version" "--json" "join-with" "reload-config" "--workspace" "floating" "--swap-focus" "--mode" "--boundaries-action" "debug-log" "resize" "visible" "close" "up" "layout" "--fail-if-noop" "--tree" "fail" "list-exec-env-vars" "--focus-follows-window" "split" "--monitor" "--pid" "mute-on" "v_tiles" "monitor-lazy-center" "--keys" "wrap-around-all-monitors" "--wrap-around" "subscribe" "horizontal" "create-implicit-container" "config" "--no-outer-gaps" "focused" "mute-off" "--all-keys" "--show-secrets" "move-node-to-scratchpad" "workspace-windows-changed" "--all" "left" "right" "swap" "--config-path" "--get" "--empty" "tiles" "--no-gui" "dfs-next" "smart-opposite" "--format" "list-modes" "focus-changed" "--dry-run" "window-detected" "move-node-to-monitor" "dfs-prev" "move" "focus" "down" "list-workspaces" "volume" "no" "stop" "debug-windows" "macos-native-minimize" "list-windows" "mouse" "next" "--dfs-index" "open-settings" "fullscreen" "focus-monitor" "focused-workspace-changed" "--current" "v_accordion" "vertical"

    set --local descriptions

    set --local literal_transitions
    set literal_transitions[1] "set inputs 1 4 58 36 59 94 38 65 6 41 66 99 68 108 15 44 70 74 16 112 17 21 76 20 114 115 19 25 26 117 27 118 121 122 123 29 85 51 88 53 127 33 56 128 34 129; set tos 124 23 99 128 76 75 116 129 72 23 130 83 11 131 48 132 87 120 8 106 133 84 134 23 24 135 127 63 23 91 136 29 114 123 14 137 109 8 78 72 23 90 23 138 23 139"
    set literal_transitions[3] "set inputs 71 13 75; set tos 3 2 3"
    set literal_transitions[5] "set inputs 57 82; set tos 5 5"
    set literal_transitions[6] "set inputs 11 22 61 86 103 48 80 46 132 133; set tos 7 7 7 7 7 7 7 7 7 7"
    set literal_transitions[7] "set inputs 11 22 61 86 103 48 80 46 132 133; set tos 7 7 7 7 7 7 7 7 7 7"
    set literal_transitions[8] "set inputs 60; set tos 9"
    set literal_transitions[11] "set inputs 13 42; set tos 10 11"
    set literal_transitions[13] "set inputs 125 116 60 23 69 97 98 84; set tos 105 105 12 105 105 105 105 13"
    set literal_transitions[14] "set inputs 78 2 60 107 47 96 49 57 77; set tos 15 16 17 18 19 19 20 16 21"
    set literal_transitions[16] "set inputs 78 2 60 107 47 96 49 57 77; set tos 15 80 17 94 19 19 20 80 21"
    set literal_transitions[17] "set inputs 90 67; set tos 113 113"
    set literal_transitions[19] "set inputs 107 2 57; set tos 22 23 23"
    set literal_transitions[21] "set inputs 12 124 90; set tos 81 81 81"
    set literal_transitions[24] "set inputs 39 64 97 98 13 116 69; set tos 25 26 27 27 28 27 27"
    set literal_transitions[25] "set inputs 10 44; set tos 24 24"
    set literal_transitions[26] "set inputs 73 87 120; set tos 24 24 24"
    set literal_transitions[27] "set inputs 13 39 64; set tos 77 68 147"
    set literal_transitions[29] "set inputs 69 40 7 79 116 91; set tos 23 22 23 23 23 23"
    set literal_transitions[31] "set inputs 13 84 75; set tos 30 31 31"
    set literal_transitions[32] "set inputs 12 2 124 102 107 32 57 90; set tos 32 33 32 34 35 34 33 32"
    set literal_transitions[33] "set inputs 32 2 102 107 57; set tos 34 33 34 35 33"
    set literal_transitions[34] "set inputs 32 2 119 102 107 57; set tos 34 33 33 34 35 33"
    set literal_transitions[37] "set inputs 81 43 14 24; set tos 38 38 38 38"
    set literal_transitions[38] "set inputs 71; set tos 23"
    set literal_transitions[39] "set inputs 89 71 13 54; set tos 39 39 40 41"
    set literal_transitions[41] "set inputs 13 89 71; set tos 56 41 41"
    set literal_transitions[42] "set inputs 39 64 97 98 116 31 69; set tos 43 44 45 45 45 42 45"
    set literal_transitions[43] "set inputs 10 44; set tos 42 42"
    set literal_transitions[44] "set inputs 120 28 73 83; set tos 42 42 42 42"
    set literal_transitions[45] "set inputs 39 64 31; set tos 57 58 45"
    set literal_transitions[46] "set inputs 13 71 75; set tos 146 46 46"
    set literal_transitions[48] "set inputs 2 107 57 35; set tos 48 47 48 95"
    set literal_transitions[49] "set inputs 32 2 102 107 57 77; set tos 50 49 50 51 49 52"
    set literal_transitions[50] "set inputs 32 2 119 102 107 57 77; set tos 50 49 49 50 51 49 52"
    set literal_transitions[52] "set inputs 12 124 90; set tos 32 32 32"
    set literal_transitions[53] "set inputs 37 54; set tos 38 38"
    set literal_transitions[54] "set inputs 23 125; set tos 55 55"
    set literal_transitions[55] "set inputs 84; set tos 23"
    set literal_transitions[57] "set inputs 10 44; set tos 45 45"
    set literal_transitions[58] "set inputs 120 28 73 83; set tos 45 45 45 45"
    set literal_transitions[59] "set inputs 125 23 84 75; set tos 60 60 59 59"
    set literal_transitions[60] "set inputs 84 75; set tos 60 60"
    set literal_transitions[62] "set inputs 71 13 75; set tos 62 61 62"
    set literal_transitions[63] "set inputs 63; set tos 65"
    set literal_transitions[64] "set inputs 63; set tos 133"
    set literal_transitions[66] "set inputs 125 13 23 116 69 97 98 84 75; set tos 31 67 31 31 31 31 31 66 66"
    set literal_transitions[68] "set inputs 10 44; set tos 27 27"
    set literal_transitions[69] "set inputs 13 62 84; set tos 70 69 69"
    set literal_transitions[71] "set inputs 3 109 95 111 130 30; set tos 71 71 71 71 71 71"
    set literal_transitions[72] "set inputs 71 13 37 54; set tos 73 74 75 75"
    set literal_transitions[73] "set inputs 71 13 37 54; set tos 73 104 75 75"
    set literal_transitions[75] "set inputs 13 71; set tos 119 75"
    set literal_transitions[76] "set inputs 104 110; set tos 76 76"
    set literal_transitions[78] "set inputs 92 45 82 57 101 100; set tos 23 23 79 79 4 23"
    set literal_transitions[79] "set inputs 57 101 82; set tos 79 4 79"
    set literal_transitions[80] "set inputs 78 2 49 60 57 77 107; set tos 15 80 20 17 80 21 94"
    set literal_transitions[81] "set inputs 12 2 78 124 60 107 77 49 57 90; set tos 81 80 15 81 17 94 21 20 80 81"
    set literal_transitions[83] "set inputs 116 13 105 62 69 97 98 84 113; set tos 69 82 69 83 69 69 69 83 69"
    set literal_transitions[84] "set inputs 2 107 57 50 47; set tos 84 85 84 86 86"
    set literal_transitions[86] "set inputs 119 2 107 57 50 47; set tos 84 84 85 84 86 86"
    set literal_transitions[87] "set inputs 11 103 13 22 61 86 48 80 46 132 133; set tos 7 7 88 7 7 7 7 7 7 7 7"
    set literal_transitions[90] "set inputs 42; set tos 23"
    set literal_transitions[91] "set inputs 2 102 107 47 32 96 57 77; set tos 92 50 93 19 50 19 92 52"
    set literal_transitions[92] "set inputs 2 102 107 47 32 96 57 77; set tos 49 50 51 19 50 19 49 52"
    set literal_transitions[95] "set inputs 119 2 107 57 35; set tos 48 48 47 48 95"
    set literal_transitions[97] "set inputs 18 5 8 106; set tos 115 115 115 115"
    set literal_transitions[99] "set inputs 97 98 13 116 69; set tos 23 23 100 23 23"
    set literal_transitions[103] "set inputs 89 71 13 37 54; set tos 111 39 112 126 41"
    set literal_transitions[105] "set inputs 60 84; set tos 110 105"
    set literal_transitions[106] "set inputs 125 13 23 116 69 97 98 71 84 75; set tos 31 108 31 31 31 31 31 62 66 106"
    set literal_transitions[107] "set inputs 71 13 75; set tos 46 146 46"
    set literal_transitions[109] "set inputs 3 96 95 109 111 30 130; set tos 71 23 71 71 71 71 71"
    set literal_transitions[111] "set inputs 89 71 13 54; set tos 111 39 112 41"
    set literal_transitions[113] "set inputs 78 2 67 60 107 49 57 90 77; set tos 15 80 113 17 94 20 80 113 21"
    set literal_transitions[114] "set inputs 13 72; set tos 89 23"
    set literal_transitions[116] "set inputs 125 60 23 116 69 97 98 84; set tos 105 118 105 105 105 105 105 13"
    set literal_transitions[117] "set inputs 60; set tos 9"
    set literal_transitions[120] "set inputs 93; set tos 23"
    set literal_transitions[121] "set inputs 125 60 23 116 69 97 98 84; set tos 105 12 105 105 105 105 105 13"
    set literal_transitions[122] "set inputs 97 98 125 116 23 69; set tos 55 55 55 55 55 55"
    set literal_transitions[123] "set inputs 13; set tos 89"
    set literal_transitions[124] "set inputs 71 43 14 24 81; set tos 37 38 38 38 38"
    set literal_transitions[125] "set inputs 89 71 13 37 54; set tos 39 39 40 126 41"
    set literal_transitions[126] "set inputs 13 71; set tos 89 23"
    set literal_transitions[127] "set inputs 71; set tos 98"
    set literal_transitions[128] "set inputs 49; set tos 36"
    set literal_transitions[129] "set inputs 37 9 54; set tos 23 23 23"
    set literal_transitions[130] "set inputs 18 5 8 13 106; set tos 115 115 115 96 115"
    set literal_transitions[131] "set inputs 131 57; set tos 131 131"
    set literal_transitions[132] "set inputs 55 71 125 23 84; set tos 140 140 55 55 54"
    set literal_transitions[134] "set inputs 52 13 86 133; set tos 123 143 123 123"
    set literal_transitions[135] "set inputs 13 116 31 69 39 64 97 98 126; set tos 89 45 42 45 43 44 45 45 22"
    set literal_transitions[136] "set inputs 75 71 125 13 84 23; set tos 136 3 60 2 59 60"
    set literal_transitions[137] "set inputs 71 37 9 54; set tos 53 38 23 38"
    set literal_transitions[138] "set inputs 89 71 13 37 54; set tos 111 125 102 126 41"
    set literal_transitions[139] "set inputs 125 116 23 69 97 98 84; set tos 55 55 55 55 55 55 122"
    set literal_transitions[140] "set inputs 55 71; set tos 140 140"
    set literal_transitions[141] "set inputs 55 71; set tos 141 141"
    set literal_transitions[142] "set inputs 71 13 37 54; set tos 73 104 75 75"
    set literal_transitions[144] "set inputs 86 133 52; set tos 123 123 123"
    set literal_transitions[145] "set inputs 97 98 116 69; set tos 23 23 23 23"
    set literal_transitions[147] "set inputs 73 87 120; set tos 27 27 27"

    set --local match_anything_transitions_from 112 40 127 146 96 88 136 47 133 106 119 85 21 143 82 10 36 65 101 20 56 63 94 28 108 118 140 139 132 89 70 3 61 117 9 51 77 2 116 67 4 22 102 52 93 100 18 104 81 107 62 32 98 113 121 30 15 74 35 110 12 148 17
    set --local match_anything_transitions_to 111 39 38 46 97 6 46 48 23 107 75 84 81 144 83 11 23 148 101 80 41 64 80 24 106 121 141 101 141 23 69 46 62 117 23 49 27 3 117 66 5 23 103 32 92 145 16 73 81 107 107 32 38 113 117 31 80 142 33 105 13 23 113
    set subword_transitions[115] "set subword_ids 1; set tos 123"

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

    set command_states 70 112 40 3 61 117 9 51 77 2 127 146 116 96 88 136 67 4 47 22 102 133 52 106 93 85 119 100 21 18 104 81 107 62 32 143 82 10 98 113 121 30 15 36 74 65 35 20 101 56 63 94 110 12 148 108 28 17 118 140 139 132 89
    set command_ids 58 58 58 63 58 59 63 59 58 58 63 58 59 58 58 63 58 41 59 59 58 18 52 59 59 59 58 58 52 59 58 52 59 59 52 58 58 58 63 63 59 58 57 20 58 18 59 20 59 58 62 59 63 63 62 58 58 63 63 63 59 63 58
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

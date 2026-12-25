import Foundation
import PreviewCore

enum ZshCompletionKind: String {
    case workspaceIDs = "workspace-ids"
    case groupIDs = "group-ids"
    case workspaceNames = "workspace-names"
}

func printZshCompletionCandidates(_ kind: ZshCompletionKind) {
    guard let store = try? WorkspaceStore(readOnly: true) else { return }
    switch kind {
    case .workspaceIDs:
        for workspace in (try? store.fetchWorkspaces()) ?? [] {
            print("\(workspace.id.uuidString)\t\(completionLabel(workspace.name))")
        }
    case .groupIDs:
        for group in (try? store.fetchGroups()) ?? [] {
            print("\(group.id.uuidString)\t\(completionLabel(group.name))")
        }
    case .workspaceNames:
        let reserved = ["-g", "--group", "-w", "--workspace", "-t", "--temp", "--temporary",
                        "--new-window", "--workspace-id", "--group-id", "-n", "--new", "-h", "--help",
                        "--zsh-completion", "--completion-candidates"]
        for workspace in (try? store.fetchWorkspaces()) ?? [] {
            let flag = "-" + workspace.name
            if completionLabel(workspace.name) == workspace.name, !reserved.contains(flag) {
                print(flag)
            }
        }
    }
}

private func completionLabel(_ value: String) -> String {
    value.components(separatedBy: CharacterSet.newlines.union(.init(charactersIn: "\t"))).joined(separator: " ")
}

let zshCompletion = #"""
#compdef ppp

_ppp_saved_ids() {
    local kind=$1 row id label
    local -a candidates
    for row in "${(@f)$(command ppp --completion-candidates "$kind")}"; do
        [[ $row == *$'\t'* ]] || continue
        id=${row%%$'\t'*}
        label=${row#*$'\t'}
        candidates+=("$id:$label")
    done
    _describe 'saved item' candidates
}

_ppp_workspace_names() {
    local -a candidates
    candidates=("${(@f)$(command ppp --completion-candidates workspace-names)}")
    compadd -a candidates
}

_ppp_commands() {
    local -a commands
    commands=(
        'list:List supported files as JSON'
        'search:Find text in files as JSON'
        'read:Read document text as JSON'
        'ocr:Recognize text in a PDF or image as JSON'
        'annotations:List PDF annotations or book highlights as JSON'
    )
    _describe 'command' commands
}

_ppp_arguments() {
    local -a positional
    case $mode in
        workspace) positional=('1:workspace folder:_directories') ;;
        new) positional=('1:document name:') ;;
        saved) positional=() ;;
        *) positional=('*:document:_files') ;;
    esac

    _arguments \
        '(-h --help)'{-h,--help}'[Show help]' \
        '--zsh-completion[Print the Zsh completion function]' \
        '(-g --group -w --workspace -n --new --workspace-id --group-id)'{-g,--group}'[Open files as a group]' \
        '(-g --group -w --workspace -n --new --workspace-id --group-id)'{-w,--workspace}'[Open a folder as a workspace]' \
        '(-t --temp --temporary)'{-t,--temp,--temporary}'[Open a temporary group or workspace]' \
        '(-g --group -w --workspace -n --new --workspace-id --group-id)'{-n,--new}'[Create a document]:document type:(pdf md markdown rtf)' \
        '(-g --group -w --workspace -n --new --workspace-id --group-id)--workspace-id[Open a saved workspace]:workspace: _ppp_saved_ids workspace-ids' \
        '(-g --group -w --workspace -n --new --workspace-id --group-id)--group-id[Open a saved group]:group: _ppp_saved_ids group-ids' \
        '--new-window[Open the saved workspace or group in a new window]' \
        "${positional[@]}"
}

_ppp() {
    local mode=files i
    if (( CURRENT > 2 )); then
        case ${words[2]} in
            list) _arguments '2:folder:_directories'; return ;;
            search) _arguments '--ocr[Read images and scanned pages too]' '2:text:' '3:folder or file:_files'; return ;;
            read|ocr|annotations) _arguments '2:document:_files'; return ;;
        esac
    fi
    for (( i = 2; i <= $#words; i++ )); do
        (( i == CURRENT )) && continue
        case ${words[i]} in
            -g|--group) mode=group ;;
            -w|--workspace) mode=workspace ;;
            -n|--new) mode=new ;;
            --workspace-id|--group-id) mode=saved ;;
        esac
    done

    if (( CURRENT == 2 )) && [[ $PREFIX != -* ]]; then
        _alternative 'commands:command:_ppp_commands' 'files:document:_files'
    elif [[ $mode == group && $PREFIX == -* ]]; then
        _alternative 'options:ppp option:_ppp_arguments' 'workspaces:workspace:_ppp_workspace_names'
    else
        _ppp_arguments
    fi
}

_ppp "$@"
"""#

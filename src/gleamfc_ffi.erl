%% Side effects that the Gleam standard library does not give on Erlang.
%% src/gleamfc_ffi.mjs has the same functions for JavaScript.
-module(gleamfc_ffi).
-export([run_command/2, run_capture/3, sleep/1, exit/1, identity/1]).

%% Runs a program and waits for it. Returns {ok, Output} if the exit code is 0.
run_command(Executable, Arguments) ->
    case os:find_executable(binary_to_list(Executable)) of
        false ->
            {error, <<"Cannot find the program ", Executable/binary>>};
        Path ->
            Port = open_port(
                {spawn_executable, Path},
                [
                    {args, [binary_to_list(A) || A <- Arguments]},
                    binary,
                    exit_status,
                    stderr_to_stdout,
                    hide
                ]
            ),
            collect(Port, [])
    end.

%% Runs a program in a directory and waits for it. Returns {ExitCode, Output},
%% also when the exit code is not 0.
run_capture(Executable, Arguments, Directory) ->
    case os:find_executable(binary_to_list(Executable)) of
        false ->
            {127, <<"Cannot find the program ", Executable/binary>>};
        Path ->
            Port = open_port(
                {spawn_executable, Path},
                [
                    {args, [binary_to_list(A) || A <- Arguments]},
                    {cd, binary_to_list(Directory)},
                    binary,
                    exit_status,
                    stderr_to_stdout,
                    hide
                ]
            ),
            collect_status(Port, [])
    end.

collect_status(Port, Output) ->
    receive
        {Port, {data, Data}} ->
            collect_status(Port, [Data | Output]);
        {Port, {exit_status, Status}} ->
            {Status, iolist_to_binary(lists:reverse(Output))}
    end.

sleep(Milliseconds) ->
    timer:sleep(Milliseconds),
    nil.

collect(Port, Output) ->
    receive
        {Port, {data, Data}} ->
            collect(Port, [Data | Output]);
        {Port, {exit_status, Status}} ->
            Text = iolist_to_binary(lists:reverse(Output)),
            case Status of
                0 -> {ok, Text};
                _ -> {error, Text}
            end
    end.

exit(Code) ->
    erlang:halt(Code).

%% Returns the value without changes. src/gleamfc/component.gleam uses it.
identity(Value) ->
    Value.

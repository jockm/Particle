# count <n>: an example of a shell script (man shell)
if $1 == ""
    echo usage: count number
    exit 1
endif
set n = 1
while $n <= $1
    echo $n
    set n = $n + 1
loop
set n =

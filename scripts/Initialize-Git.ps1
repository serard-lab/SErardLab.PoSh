param(
    [string]$UserName = "Stéphane Érard",
    [string]$UserEmail = "364145874+serard-lab@users.noreply.github.com"
)
git config --global init.defaultObjectFormat sha256
git config --global user.name "$UserName"
git config --global user.email "$UserEmail"

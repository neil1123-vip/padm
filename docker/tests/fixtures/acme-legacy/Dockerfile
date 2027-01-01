FROM padm-local/padm-ops:control-4c4b

# 单独保留旧版 HTTP-01 客户端，验证已有 P-256 账户的跨版本续期。
ADD --checksum=sha256:c7d68b021cfd6380ea83a82962abde5b484779fee0b97d38681dfa1396bbc8d7 --chmod=0755 https://raw.githubusercontent.com/acmesh-official/acme.sh/3.1.6/acme.sh /opt/acme/acme.sh

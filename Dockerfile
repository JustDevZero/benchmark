FROM alpine:3.20

RUN apk add --no-cache apache2-utils curl bash gawk coreutils ca-certificates

WORKDIR /work

ENTRYPOINT ["/bin/bash"]

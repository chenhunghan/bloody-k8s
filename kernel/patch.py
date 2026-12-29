#!/usr/bin/env python3
"""Changes the kernel's source: lets the node forward what the VMM gives it.

bend-vmm hands over TCP segments from the Mac with checksum 0, marked as valid.
That is enough for a segment that stays in the VM, but the mark is lost when the
node forwards the segment to another node, which then drops it. Marked instead
as "checksum to be filled in", it is completed on its way out.
"""
from pathlib import Path

driver = Path("linux-7.3/drivers/net/virtio_net.c")
at = """static void virtnet_receive_done(struct virtnet_info *vi, struct receive_queue *rq,
				 struct sk_buff *skb, u8 flags)
{
"""
use = "\tif (virtio_net_handle_csum_offload(skb, &hdr->hdr, vi->rx_tnl_csum)) {\n"
helper = """/* bloody-k8s: completes the header of a TCP segment that came without a checksum. */
static void virtnet_tcp_csum_partial(struct virtnet_info *vi, struct sk_buff *skb,
				     struct virtio_net_hdr *hdr)
{
	unsigned int start;
	struct iphdr *ip;
	struct tcphdr *th;

	if (!(hdr->flags & VIRTIO_NET_HDR_F_DATA_VALID) ||
	    !pskb_may_pull(skb, ETH_HLEN + sizeof(*ip)) ||
	    ((struct ethhdr *)skb->data)->h_proto != htons(ETH_P_IP))
		return;
	ip = (struct iphdr *)(skb->data + ETH_HLEN);
	start = ETH_HLEN + ip->ihl * 4;
	if (ip->version != 4 || ip->ihl < 5 || ip->protocol != IPPROTO_TCP ||
	    ip_is_fragment(ip) || ntohs(ip->tot_len) < ip->ihl * 4 + sizeof(*th) ||
	    !pskb_may_pull(skb, start + sizeof(*th)))
		return;
	ip = (struct iphdr *)(skb->data + ETH_HLEN);
	th = (struct tcphdr *)(skb->data + start);
	if (th->check)
		return;
	th->check = ~csum_tcpudp_magic(ip->saddr, ip->daddr, ntohs(ip->tot_len) - ip->ihl * 4,
				       IPPROTO_TCP, 0);
	hdr->flags = VIRTIO_NET_HDR_F_NEEDS_CSUM;
	hdr->csum_start = cpu_to_virtio16(vi->vdev, start);
	hdr->csum_offset = cpu_to_virtio16(vi->vdev, offsetof(struct tcphdr, check));
}

"""
includes = "#include <linux/virtio_net.h>\n"

text = driver.read_text()
if helper not in text:
    for part in (at, use, includes):
        assert text.count(part) == 1, part
    text = text.replace(includes, includes + "#include <linux/ip.h>\n#include <linux/tcp.h>\n#include <net/ip.h>\n#include <net/tcp.h>\n")
    text = text.replace(use, "\tvirtnet_tcp_csum_partial(vi, skb, &hdr->hdr);\n" + use)
    driver.write_text(text.replace(at, helper + at))

"""Compile the patched kernel helpers in isolation with mocked AUX and PCI devices."""
from pathlib import Path
import subprocess as sp
import tempfile
import sys

root=Path(sys.argv[1])/'drivers/gpu/drm/i915/display'
q=(root/'intel_quirks.c').read_text()
p=(root/'intel_psr.c').read_text()
h=(root/'intel_quirks.h').read_text()
def extract(src, start, end='\n}'):
    a=src.index(start)
    return src[a:src.index(end,a)+len(end)]+'\n'
code=r"""
#include <stdint.h>
#include <stdbool.h>
#include <assert.h>
#include <string.h>
#include <stdio.h>
#include <sys/types.h>
typedef uint8_t u8;
typedef uint16_t __le16;
#define BIT(n) (1u<<(n))
#define cpu_to_le16(x) (x)
#define le16_to_cpu(x) (x)
#define max_t(t,x,y) ((t)(x)>(t)(y)?(t)(x):(t)(y))
#define DP_PSR2_SU_GRANULARITY_REQUIRED 32
#define DP_PSR2_SU_X_GRANULARITY 114
#define DP_PSR2_SU_Y_GRANULARITY 116
#define DEVICE_ID_ANY 0
#define PCI_ANY_ID -1
#define SINK_OUI(x,y,z) {x,y,z}
#define ARRAY_SIZE(x) ((int)(sizeof(x)/sizeof(*x)))
struct pci_dev { int device, subsystem_vendor, subsystem_device; };
struct drm { struct pci_dev *dev; };
struct intel_display {struct drm *drm;};
struct intel_dp {struct intel_display *display; struct {unsigned mask;} quirks; int aux;};
struct drm_dp_dpcd_ident {u8 oui[3], device_id[6];};
struct intel_connector { struct {struct {u8 dpcd[2]; int su_w_granularity,su_y_granularity;} psr_caps;} dp;};
#define to_intel_display(x) ((x)->display)
#define to_pci_dev(x) (x)
#define mem_is_zero(p,n) (!memcmp(p,(u8[6]){0},n))
#define drm_info(d, ...) ((void)(d))
#define drm_dbg_kms(d, ...) ((void)(d))
static ssize_t drm_dp_dpcd_read(int *aux,int reg,void *out,size_t len) {
 if (reg==114) *(__le16*)out=3120;
 else if (*aux<0) return -1;
 else *(u8*)out=*aux;
 return len;
}
"""
code+=extract(h,'enum intel_quirk_id {','\n};')
code+=extract(q,'struct intel_dpcd_quirk {','\n};')
for name in ['static void intel_set_dpcd_quirk(', 'bool intel_has_dpcd_quirk(', 'static void quirk_psr2_min_su_y_granularity_8(']:
    code+=extract(q,name)
code+='static const struct intel_dpcd_quirk intel_dpcd_quirks[] = {\n'+extract(q,'/* Xiaomi Book Pro 14 2026, TM2424','\n};')
code+=extract(q,'void intel_init_dpcd_quirks(')
code+=extract(p,'static void _psr_compute_su_granularity(')
code+=r"""
int main(void) {
 int count=0;
 for(int mismatch=0;mismatch<=6;mismatch++) {
  struct pci_dev pci={0xb080,0x1d72,0x2424};
  struct drm drm={&pci};
  struct intel_display display={&drm};
  struct intel_dp dp={.display=&display};
  struct drm_dp_dpcd_ident ident={.oui={0x94,0x0b,0xd5}};
  if(mismatch==1) pci.device++;
  if(mismatch==2) pci.subsystem_vendor++;
  if(mismatch==3) pci.subsystem_device++;
  if(mismatch>=4) ident.oui[mismatch-4]++;
  intel_init_dpcd_quirks(&dp,&ident);
  for(int n=-1;n<=255;n++) for(int required=0;required<=1;required++) {
   dp.aux=n;
   struct intel_connector c={0};
   c.dp.psr_caps.dpcd[1]=required?0x30:0;
   _psr_compute_su_granularity(&dp,&c);
   int want=(!required||n<0)?4:(n?n:1);
   if(!mismatch && want<8) want=8;
   assert(c.dp.psr_caps.su_y_granularity==want);
   assert(c.dp.psr_caps.su_w_granularity==(required?3120:4));
   count++;
  }
 }
 printf("%d simulated cases passed\n",count);
}
"""
with tempfile.TemporaryDirectory() as d:
    out=Path(d)/'test'
    sp.run(['gcc','-Wall','-Wextra','-Werror','-x','c','-','-o',out],input=code,text=True,check=True)
    sp.run([out],check=True)

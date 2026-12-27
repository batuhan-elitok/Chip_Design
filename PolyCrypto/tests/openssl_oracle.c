/* Test-only deterministic oracle for OpenSSL >=3.5 ML-KEM-1024. Public test fixtures only. */
#include <openssl/evp.h>
#include <openssl/params.h>
#include <openssl/err.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static void need(int ok){if(!ok){ERR_print_errors_fp(stderr);exit(1);}}
static void readfile(const char *f,unsigned char *b,size_t n){FILE *p=fopen(f,"rb");need(p!=NULL);need(fread(b,1,n,p)==n);need(fgetc(p)==EOF);fclose(p);}
static void writefile(const char *f,unsigned char *b,size_t n){FILE *p=fopen(f,"wb");need(p!=NULL);need(fwrite(b,1,n,p)==n);need(fclose(p)==0);}
int main(int argc,char **argv){
    unsigned char seed[64],m[32],ek[1568],dk[3168],ct[1568],ss[32];
    size_t a,b;EVP_PKEY *key=NULL;EVP_PKEY_CTX *ctx=NULL;
    if(argc!=2)return 2;
    if(strcmp(argv[1],"generate")==0){
        readfile("seed.bin",seed,64);readfile("m.bin",m,32);
        ctx=EVP_PKEY_CTX_new_from_name(NULL,"ML-KEM-1024",NULL);need(ctx!=NULL);
        OSSL_PARAM p[]={OSSL_PARAM_construct_octet_string("seed",seed,64),OSSL_PARAM_construct_end()};
        need(EVP_PKEY_keygen_init(ctx)>0);need(EVP_PKEY_CTX_set_params(ctx,p)>0);need(EVP_PKEY_generate(ctx,&key)>0);
        need(EVP_PKEY_get_octet_string_param(key,"pub",ek,sizeof ek,&a)>0 && a==sizeof ek);
        need(EVP_PKEY_get_octet_string_param(key,"priv",dk,sizeof dk,&a)>0 && a==sizeof dk);
        writefile("oracle_ek.bin",ek,sizeof ek);writefile("oracle_dk.bin",dk,sizeof dk);
        EVP_PKEY_CTX_free(ctx);ctx=EVP_PKEY_CTX_new_from_pkey(NULL,key,NULL);need(ctx!=NULL);
        OSSL_PARAM p2[]={OSSL_PARAM_construct_octet_string("ikme",m,32),OSSL_PARAM_construct_end()};
        need(EVP_PKEY_encapsulate_init(ctx,p2)>0);a=sizeof ct;b=sizeof ss;
        need(EVP_PKEY_encapsulate(ctx,ct,&a,ss,&b)>0 && a==sizeof ct && b==sizeof ss);
        writefile("oracle_ct.bin",ct,sizeof ct);writefile("oracle_ss.bin",ss,sizeof ss);
    }else if(strcmp(argv[1],"decap")==0){
        readfile("dk.bin",dk,sizeof dk);readfile("ct.bin",ct,sizeof ct);
        ctx=EVP_PKEY_CTX_new_from_name(NULL,"ML-KEM-1024",NULL);need(ctx!=NULL);
        OSSL_PARAM p[]={OSSL_PARAM_construct_octet_string("priv",dk,sizeof dk),OSSL_PARAM_construct_end()};
        need(EVP_PKEY_fromdata_init(ctx)>0);need(EVP_PKEY_fromdata(ctx,&key,EVP_PKEY_KEYPAIR,p)>0);
        EVP_PKEY_CTX_free(ctx);ctx=EVP_PKEY_CTX_new_from_pkey(NULL,key,NULL);need(ctx!=NULL);
        need(EVP_PKEY_decapsulate_init(ctx,NULL)>0);a=sizeof ss;
        need(EVP_PKEY_decapsulate(ctx,ss,&a,ct,sizeof ct)>0 && a==sizeof ss);
        writefile("oracle_decap.bin",ss,sizeof ss);
    }else return 2;
    EVP_PKEY_CTX_free(ctx);EVP_PKEY_free(key);return 0;
}

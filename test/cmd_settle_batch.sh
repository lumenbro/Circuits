#!/bin/bash

# Submit Settlement Batch
# Contract: CBTUW7B3TEJOJESMSOVZIXQXW6ISGV3KYB2BL4UGPZA5EBMP2LHTM67L

stellar contract invoke \
    --network testnet \
    --source deployer \
    --id CBTUW7B3TEJOJESMSOVZIXQXW6ISGV3KYB2BL4UGPZA5EBMP2LHTM67L \
    -- \
    settle_batch \
    --proof '{
        "a": {"bytes":"0014c1a4b4469f0cefef52397b129995ae57e586f146c70bfe30f8937f8a1be919ada315c2644f1c81b8201bf45eab58032705cce00961ba30e578fbacc49ffb"},
        "b": {"bytes":"2643680c6edc3dcdd1a02508510fe0847e113f1a17999ff80ceca804a82e8e3630365fd96774612b068ac66afa1dcceae51d253eaebd6eb5589b509c7e43f3db10408328f39006bc1ea6dbb016d3494302dbcaa91025f37a4822d4c0e3d78ad912c53568163ca5881c468c3985e2c51b4be8dc58c1c8fb18a96398c10bd6f58a"},
        "c": {"bytes":"2ee61b5619f4a5294e6d8b36d43865e6e3fa92062693e8c0df7bdc2f14585237235dd1de1000a1eeb57d121975957f4aff8d83ba65048bbd7baa00d7b260ee15"}
    }' \
    --batch '{
        "old_state_root": {"bytes":"2134e76ac5d21aab186c2be1dd8f84ee880a1e46eaf712f9d371b6df22191f3e"},
        "new_state_root": {"bytes":"2134e76ac5d21aab186c2be1dd8f84ee880a1e46eaf712f9d371b6df22191f3e"},
        "old_nullifier_root": {"bytes":"2134e76ac5d21aab186c2be1dd8f84ee880a1e46eaf712f9d371b6df22191f3e"},
        "new_nullifier_root": {"bytes":"2134e76ac5d21aab186c2be1dd8f84ee880a1e46eaf712f9d371b6df22191f3e"},
        "deposit_commitments": [],
        "transfer_count": 0
    }' \
    --withdrawal_auths '[]' \
    --relayer deployer
